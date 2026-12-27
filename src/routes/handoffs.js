import { createHash, randomUUID } from "node:crypto";
import { requireAuthenticatedUser } from "../lib/roles.js";
import { isCareReceiverActive } from "../lib/receiver-state.js";
import { canViewTask, eligibleAssigneeUserIdsForReceiver, taskCapabilities } from "../lib/access.js";

// The TaskHandoff row is both the per-occurrence CAS record and the durable
// in-app alert. No notification payload, comment or event exposes a refusal.
const emptyOffer = {
  pendingID: null, offeredBy: null, helperId: null, expiresAt: null, offerStamp: null,
};
const unavailable = () => failure(404, "Task unavailable");
const conflict = () => failure(409, "Task or request changed. Refresh and try again.");
function failure(statusCode, message) {
  return Object.assign(new Error(message), { statusCode });
}
const stamp = values => createHash("sha256").update(JSON.stringify(values)).digest("hex");
const taskFields = {
  id: true, circleId: true, recipientId: true, creatorId: true, assigneeId: true,
  updatedAt: true, completedAt: true, archivedAt: true, status: true, dueAt: true,
  recurrenceFrequency: true, seriesId: true,
};

async function loadPeople(tx, circleId, recipientIds) {
  const members = await tx.circleMember.findMany({
    where: { circleId },
    select: { userId: true, id: true, role: true, circleId: true, user: { select: { name: true } } },
  });
  const receivers = await tx.careRecipient.findMany({
    where: { circleId, id: { in: recipientIds } },
    select: {
      id: true, circleId: true, receiverUserId: true, activationStatus: true, updatedAt: true,
      accessGrants: { where: { revokedAt: null }, select: {
        id: true, recipientId: true, memberId: true, updatedAt: true,
      } },
    },
  });
  return {
    members,
    memberByUser: new Map(members.map(m => [m.userId, m])),
    receiverById: new Map(receivers.map(r => [r.id, r])),
  };
}

function project(task, people, actor, now) {
  const receiver = people.receiverById.get(task.recipientId);
  if (!task.assigneeId || !receiver || !isCareReceiverActive(receiver) ||
      task.completedAt || task.archivedAt || !["PENDING", "IN_PROGRESS"].includes(task.status)) return null;
  const access = userId => {
    const member = people.memberByUser.get(userId);
    const accessGrant = receiver.accessGrants.find(g => g.memberId === member?.id);
    return { userId, member, task, receiver, accessGrant };
  };
  const visible = id => {
    const ctx = access(id);
    return ctx.member?.role !== "RECIPIENT" && canViewTask(ctx);
  };
  if (!visible(actor)) return null;
  const ownerId = task.assigneeId;
  const record = task.handoff;
  const current = record?.ownerId === ownerId && record?.recipientId === receiver.id ? record : null;
  // Legacy recurrence workers inherit the assignee. Never let a one-off
  // acceptance become the owner of a future occurrence.
  const supported = task.recurrenceFrequency === "NONE" && !task.seriesId;
  const identity = id => {
    const { member, accessGrant } = access(id);
    return [id, member?.id, member?.role, accessGrant?.id, accessGrant?.updatedAt];
  };
  const taskKey = [task.id, task.updatedAt, task.status, task.dueAt, receiver.id,
    receiver.updatedAt, identity(ownerId)];
  const offerStamp = (sender, helper) => stamp([taskKey, identity(sender), identity(helper)]);
  const eligible = sender => {
    if (!supported || !visible(sender)) return [];
    const ctx = access(sender);
    const assign = taskCapabilities(ctx).canAssign;
    // An assigned caregiver who cannot assign directly can ask an organizer
    // to take responsibility. Acceptance is required in either direction.
    if (!assign && sender !== ownerId) return [];
    const allowed = new Set(eligibleAssigneeUserIdsForReceiver({
      member: ctx.member, receiver, circleMembers: people.members,
      activeRecipientAccesses: receiver.accessGrants,
    }));
    return people.members.filter(m => (assign || m.role === "ADMIN") &&
      m.userId !== ownerId && m.userId !== sender && allowed.has(m.userId) && visible(m.userId));
  };
  const pending = current?.pendingID && current.expiresAt > now &&
    current.offerStamp === offerStamp(current.offeredBy, current.helperId) &&
    eligible(current.offeredBy).some(m => m.userId === current.helperId) ? current : null;
  const helper = pending?.helperId === actor;
  const sender = pending?.offeredBy === actor;
  const owner = actor === ownerId;
  const organizer = access(actor).member.role === "ADMIN";
  const uncovered = !!current?.uncovered;
  const actions = [];
  const candidates = pending ? [] : eligible(actor)
    .map(m => ({ id: m.userId, name: m.user.name })).sort((a,b) => a.id.localeCompare(b.id));
  if (candidates.length) actions.push("offer");
  if (helper) actions.push("accept", "decline");
  if (sender || (pending && owner)) actions.push("cancel");
  if (owner && supported) actions.push(uncovered ? "cover" : "release");
  const reveal = helper || sender || (owner && pending);
  const view = {
    ownerId, uncovered, actions, candidates,
    pendingID: reveal ? pending.pendingID : null,
    expiresAt: reveal ? pending.expiresAt : null,
    version: stamp([taskKey, identity(actor), record?.revision, actions, candidates.map(c => identity(c.id))]),
  };
  const kind = helper ? "request" : uncovered && (owner || organizer) ? "uncovered"
    : sender ? "pending" : current?.acceptedFor === actor ? "accepted" : null;
  return { view, kind, offerStamp, pending };
}

async function change(tx, task, people, actor, body) {
  const now = new Date();
  const before = project(task, people, actor, now);
  if (!before) throw unavailable();
  const { version, action, helperId, expiresAt, pendingID } = body;
  if (version !== before.view.version || !before.view.actions.includes(action)) throw conflict();
  if (["accept", "decline", "cancel"].includes(action) &&
      (!pendingID || pendingID !== before.view.pendingID)) throw conflict();

  const data = {
    ...emptyOffer, ownerId: task.assigneeId, recipientId: task.recipientId,
    revision: randomUUID(), uncovered: before.view.uncovered, acceptedFor: null,
  };
  if (action === "offer") {
    if (!before.view.candidates.some(c => c.id === helperId)) throw conflict();
    const expiry = new Date(expiresAt);
    if (typeof expiresAt !== "string" || !/(Z|[+-]\d\d:\d\d)$/.test(expiresAt) ||
        !(expiry > now && expiry.getTime() <= now.getTime() + 86400000)) {
      throw failure(400, "Choose an expiry within 24 hours.");
    }
    Object.assign(data, {
      offeredBy: actor, helperId, pendingID: randomUUID(), expiresAt: expiry,
      offerStamp: before.offerStamp(actor, helperId),
    });
  } else if (action === "accept") {
    const changed = await tx.task.updateMany({
      where: { id: task.id, circleId: task.circleId, recipientId: task.recipientId,
        assigneeId: task.assigneeId, updatedAt: task.updatedAt, status: task.status,
        archivedAt: null, completedAt: null },
      data: { assigneeId: actor },
    });
    if (changed.count !== 1 || before.pending.expiresAt <= new Date()) throw conflict();
    Object.assign(data, { ownerId: actor, uncovered: false, acceptedFor: before.pending.offeredBy });
  } else if (action === "release" || action === "cover") {
    data.uncovered = action === "release";
  }
  if (task.handoff) {
    const changed = await tx.taskHandoff.updateMany({
      where: { taskId: task.id, revision: task.handoff.revision }, data,
    });
    if (changed.count !== 1) throw conflict();
  } else {
    await tx.taskHandoff.create({ data: { taskId: task.id, ...data } });
  }
  const updated = await tx.task.findUnique({
    where: { id: task.id }, select: { ...taskFields, handoff: true },
  });
  return project(updated, people, actor, new Date()).view;
}

export default async function handoffs(app) {
  const path = "/circles/:id/tasks/:taskId/handoff";
  const handle = (operation) => async (req, reply) => {
    const actor = requireAuthenticatedUser(req, reply);
    if (!actor) return reply;
    const { id: circleId, taskId } = req.params;
    reply.header("Cache-Control", "no-store");
    try {
      return await app.db.$transaction(async tx => {
        const member = await tx.circleMember.findUnique({
          where: { userId_circleId: { userId: actor, circleId } },
        });
        if (!member || member.role === "RECIPIENT") throw unavailable();
        if (operation === "alerts") {
          const rows = await tx.taskHandoff.findMany({
            where: { task: { circleId, archivedAt: null, completedAt: null }, OR: [
              { helperId: actor }, { offeredBy: actor }, { acceptedFor: actor }, { uncovered: true },
            ] },
            include: { task: { select: taskFields } },
          });
          if (!rows.length) return [];
          const people = await loadPeople(tx, circleId, [...new Set(rows.map(row => row.recipientId))]);
          const now = new Date();
          return rows.flatMap(row => {
            const kind = project({ ...row.task, handoff: row }, people, actor, now)?.kind;
            return kind ? [{ taskId: row.taskId, kind }] : [];
          });
        }
        const task = await tx.task.findFirst({
          where: { id: taskId, circleId }, select: { ...taskFields, handoff: true },
        });
        if (!task?.recipientId) throw unavailable();
        const people = await loadPeople(tx, circleId, [task.recipientId]);
        if (operation === "change") return change(tx, task, people, actor, req.body ?? {});
        const result = project(task, people, actor, new Date());
        if (!result) throw unavailable();
        return result.view;
      }, { isolationLevel: "Serializable" });
    } catch (err) {
      if (["P2034", "P2002"].includes(err.code)) throw conflict();
      throw err;
    }
  };
  app.get(path, handle("get"));
  app.post(path, handle("change"));
  app.get("/circles/:id/handoff-alerts", handle("alerts"));
}
