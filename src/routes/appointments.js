import { requireAuthenticatedUser } from "../lib/roles.js";
import { isCareReceiverActive } from "../lib/receiver-state.js";
import { canViewTask, isCareOrganizer } from "../lib/access.js";

const base = "/circles/:id/appointments";
const receiverSelect = {
  id: true, circleId: true, activationStatus: true, receiverUserId: true,
  accessGrants: {
    where: { revokedAt: null },
    select: { id: true, memberId: true, grantedAt: true, revokedAt: true },
  },
};
const include = {
  recipient: { select: receiverSelect },
  creator: true,
  viewers: { include: { member: true } },
  links: { select: { task: { select: {
    id: true, creatorId: true, assigneeId: true, circleId: true, recipientId: true, archivedAt: true,
  } } } },
};

class PlannerError extends Error {
  constructor(statusCode, message) {
    super(message);
    this.statusCode = statusCode;
  }
}
function check(ok, status = 400, message = "Invalid appointment details") {
  if (!ok) throw new PlannerError(status, message);
}

function text(value, max = 160) {
  check(typeof value === "string" && value.trim() && value.length <= max);
  return value.trim();
}

function list(value, max) {
  check(Array.isArray(value) && value.length <= max);
  const result = value.map(item => text(item));
  check(new Set(result).size === result.length);
  return result;
}

// Input is an absolute UTC instant, never a local wall time guessed by the server.
function parseFields(body, creating) {
  const fields = {};
  if (creating || "title" in body) fields.title = text(body.title);
  if (creating || "startsAt" in body || "timeZone" in body) {
    const raw = text(body.startsAt);
    check(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,3})?Z$/.test(raw));
    const instant = new Date(raw);
    check(Number.isFinite(+instant) && instant.toISOString().slice(0, 19) === raw.slice(0, 19));
    const zone = text(body.timeZone);
    check(zone === "UTC" || zone === "GMT" || zone.includes("/"));
    try {
      new Intl.DateTimeFormat("en", { timeZone: zone });
    } catch {
      throw new PlannerError(400, "Invalid appointment time zone");
    }
    fields.startsAt = instant;
    fields.timeZone = zone;
  }
  if ("needs" in body) fields.needs = list(body.needs, 20);
  return fields;
}

// Membership or grant replacement must not silently restore a prior audience.
function stamp(member, receiver) {
  if (member.circleId !== receiver.circleId) return null;
  if (isCareOrganizer(member)) return "ADMIN";
  if (member.role !== "MEMBER") return null;
  const grant = receiver.accessGrants.find(g => g.memberId === member.id && !g.revokedAt);
  return grant ? grant.id + "/" + grant.grantedAt.toISOString() : null;
}

function present(event, member) {
  const { recipient: receiver, creator } = event;
  if (!isCareReceiverActive(receiver) || !isCareOrganizer(creator)
      || creator.circleId !== receiver.circleId || !stamp(member, receiver)) return null;
  const owner = creator.id === member.id;
  const viewers = event.viewers.filter(v => v.grantStamp === stamp(v.member, receiver));
  if (!owner && !viewers.some(v => v.member.id === member.id)) return null;
  const accessGrant = receiver.accessGrants.find(g => g.memberId === member.id);
  const taskIds = event.links.map(l => l.task).filter(task =>
    task.circleId === receiver.circleId && task.recipientId === receiver.id && !task.archivedAt &&
    canViewTask({ member, userId: member.userId, task, receiver, accessGrant })
  ).map(t => t.id);
  return {
    id: event.id, circleId: receiver.circleId, recipientId: receiver.id, creatorId: creator.userId,
    title: event.title, startsAt: event.startsAt, timeZone: event.timeZone, canEdit: owner,
    version: event.version, taskIds,
    audienceIds: owner ? viewers.map(v => v.member.userId) : [],
    needs: owner ? event.needs : [],
  };
}

async function receiverFor(tx, circleId, id) {
  const receiver = await tx.careRecipient.findFirst({
    where: { id: text(id), circleId }, select: receiverSelect,
  });
  check(receiver && isCareReceiverActive(receiver), 409, "Select an active care receiver");
  return receiver;
}

async function candidates(tx, receiver, member) {
  const members = await tx.circleMember.findMany({
    where: { circleId: receiver.circleId },
    include: { user: { select: { name: true } } },
  });
  return members.filter(m => m.id !== member.id && stamp(m, receiver));
}

async function write(tx, member, req) {
  const { id: circleId, appointmentId } = req.params;
  const creating = req.method === "POST";
  const body = req.body ?? {};
  check(typeof body === "object" && !Array.isArray(body));
  const allowed = ["title", "startsAt", "timeZone", "audienceIds", "taskIds", "needs", "recipientId"];
  if (!creating) allowed.push("version");
  check(Object.keys(body).every(key => allowed.includes(key)));
  let event;
  if (!creating) {
    const version = body.version ?? (req.method === "DELETE" ? Number(req.query?.version) : undefined);
    check(Number.isInteger(version) && version > 0 && version <= 2147483647);
    event = await tx.careEvent.findFirst({
      where: { id: appointmentId, creatorMemberId: member.id, recipient: { circleId } },
    });
    check(event, 404, "Appointment unavailable");
    check(event.version === version, 409, "Appointment changed. Refresh and try again.");
    if (req.method === "DELETE") {
      // Foreign keys remove the join rows only. Task deadlines and owners survive.
      const result = await tx.careEvent.deleteMany({ where: { id: appointmentId, version } });
      check(result.count === 1, 409, "Appointment changed");
      return { ok: true };
    }
    check(!("recipientId" in body) || body.recipientId === event.recipientId);
  }

  const receiver = await receiverFor(tx, circleId, event?.recipientId ?? body.recipientId);
  const data = parseFields(body, creating);
  if ("taskIds" in body) {
    const ids = list(body.taskIds, 100);
    const count = await tx.task.count({ where: {
      id: { in: ids }, circleId, recipientId: receiver.id, archivedAt: null,
    } });
    check(count === ids.length, 409, "Review linked tasks for this receiver");
    data.links = { ...(!creating && { deleteMany: {} }), create: ids.map(taskId => ({ taskId })) };
  }
  if ("audienceIds" in body) {
    const ids = list(body.audienceIds, 100);
    const eligible = await candidates(tx, receiver, member);
    const create = ids.map(id => {
      const viewer = eligible.find(m => m.userId === id);
      check(viewer, 409, "Review who can see this appointment");
      return { memberId: viewer.id, grantStamp: stamp(viewer, receiver) };
    });
    data.viewers = { ...(!creating && { deleteMany: {} }), create };
  }

  if (creating) {
    return present(await tx.careEvent.create({
      data: { ...data, creatorMemberId: member.id, recipientId: receiver.id }, include,
    }), member);
  }
  const updated = await tx.careEvent.update({
    where: { id: appointmentId, version: event.version, creatorMemberId: member.id },
    data: { ...data, version: { increment: 1 } }, include,
  });
  return present(updated, member);
}

export default async function appointments(app) {
  function route(method, suffix, run, organizerOnly = true) {
    app.route({ method, url: base + suffix, async handler(req, reply) {
      reply.header("Cache-Control", "private, no-store");
      const userId = requireAuthenticatedUser(req, reply);
      if (!userId) return reply;
      const circleId = req.params.id;
      try {
        const result = await app.db.$transaction(async tx => {
          const member = await tx.circleMember.findUnique({
            where: { userId_circleId: { userId, circleId } },
          });
          check(member && (!organizerOnly || isCareOrganizer(member)), 403, "Not authorized");
          return run(tx, member, req);
        }, { isolationLevel: "Serializable" });
        return reply.code(method === "POST" ? 201 : 200).send(result);
      } catch (error) {
        if (error instanceof PlannerError) return reply.code(error.statusCode).send({ error: error.message });
        if (["P2034", "P2025", "P2003", "P2002"].includes(error.code)) {
          return reply.code(409).send({ error: "Details changed. Refresh and try again." });
        }
        return reply.code(500).send({ error: "Appointment unavailable" });
      }
    } });
  }
  route("GET", "", async (tx, member) => {
    const rows = await tx.careEvent.findMany({
      where: {
        recipient: { circleId: member.circleId },
        OR: [{ creatorMemberId: member.id }, { viewers: { some: { memberId: member.id } } }],
      },
      include, orderBy: [{ startsAt: "asc" }, { id: "asc" }],
    });
    return rows.map(row => present(row, member)).filter(Boolean);
  }, false);
  route("GET", "/audience", async (tx, member, req) => {
    const receiver = await receiverFor(tx, member.circleId, req.query?.recipientId);
    return (await candidates(tx, receiver, member)).map(m => ({ id: m.userId, name: m.user.name }));
  });
  route("POST", "", write);
  route("PATCH", "/:appointmentId", write);
  route("DELETE", "/:appointmentId", write);
}
