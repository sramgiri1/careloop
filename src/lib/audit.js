import { AsyncLocalStorage } from "node:async_hooks";
import { createHmac, randomUUID } from "node:crypto";

import { auditWindows } from "./audit-policy.js";

const context = new AsyncLocalStorage();
const days = auditWindows();
const models = {
  user: "security", authIdentity: "security", passwordResetCode: "security",
  agreementReceipt: "access", careCircle: "access", invitation: "access",
  careRecipient: "access", circleMember: "access", careRecipientAccess: "access",
  careRecipientEntitlement: "access", premiumUpgradeRequest: "access",
  task: "care", taskComment: "care", reminder: "delivery", digestLog: "delivery",
  careEvent: "access", careEventTask: "access", careEventViewer: "access",
  taskHandoff: "care", deletionCase: "oversight",
};
const writes = new Set(["create","createMany","update","updateMany","upsert","delete","deleteMany"]);
const roles = new Set(["ADMIN","MEMBER","RECIPIENT"]);
const references = {
  userId:"user", memberId:"circleMember", assigneeId:"user", recipientId:"careRecipient",
  taskId:"task", eventId:"careEvent", grantedById:"user", helperId:"user", ownerId:"user",
  proxyAuthorizedById:"user", receiverUserId:"user", consentAttestedById:"user",
};
const flags = ["caregiverSharingPaused","status","activationStatus","role","notificationPreview","notifDigest",
  "notifAssignments","notifEscalations","uncovered","provider"];

export function alias(kind, id) {
  if (typeof id !== "string" || !id) return null;
  const key = process.env.AUDIT_REFERENCE_KEY || process.env.AUTH_TOKEN_SECRET;
  if (!key) throw new Error("Audit reference key required");
  return createHmac("sha256", key).update(JSON.stringify(["audit-v1", kind, id])).digest("hex");
}

export function auditPrincipal(userId) {
  const request = context.getStore();
  if (request) request.actor = userId;
}

export async function record(db, action, category, facts, options = {}) {
  const scope = context.getStore();
  const actor = options.actor ?? scope?.actor ?? scope?.req?.userId;
  const data = {
    action, category, facts, requestId: scope?.id ?? randomUUID(),
    actorRef: alias("user", actor), actorRole: scope?.role ?? null,
    circleRef: alias("careCircle", options.circle ?? scope?.circle),
    objectRef: options.objectRef ?? null, source: options.source ?? (scope ? "api" : "worker"),
    outcome: options.outcome ?? "success",
    expiresAt: new Date(Date.now() + days[category] * 86400000),
  };
  await db.auditEntry.create({ data, select: { id: true } });
}

// No request bodies, URLs, arbitrary field codes, free text or provider responses.
function state(row) {
  const result = {};
  for (const key of flags) {
    const val = row?.[key];
    if (typeof val === "boolean" || (typeof val === "string" &&
        (/^[A-Z_]{2,30}$/.test(val) || ["private","balanced","detailed"].includes(val)))) result[key] = val;
  }
  for (const [key, model] of Object.entries(references)) {
    if (row && Object.hasOwn(row, key)) result[key] = alias(model, row[key]);
  }
  if (row && Object.hasOwn(row,"revokedAt")) result.active = !row.revokedAt;
  if (row && Object.hasOwn(row,"pendingID")) result.offered = Boolean(row.pendingID);
  return result;
}

async function mutate(tx, model, operation, args) {
  const { where } = args;
  const trackPrevious = ["circleMember","careRecipientAccess","careRecipient","task","invitation","careRecipientEntitlement"].includes(model);
  const before = trackPrevious && ["update","upsert"].includes(operation)
    ? await tx[model].findUnique({ where }) : null;
  const result = await tx[model][operation](args);
  if (result.count === 0) return result;
  const facts = state(result);
  if (model === "careRecipientAccess" && result.grantedAt) {
    facts.generation = alias("generation",result.id + "/" + result.grantedAt.toISOString());
  }
  if (model === "careEvent" && Array.isArray(result.viewers)) {
    facts.viewers = result.viewers.map(v => alias("circleMember", v.memberId));
  }
  if (model === "taskHandoff") {
    const action = context.getStore()?.req?.body?.action;
    if (["offer","accept","decline","cancel","release","cover"].includes(action)) facts.decision = action;
  }
  if (before) facts.before = state(before);
  if (Number.isInteger(result.count)) facts.count = result.count;
  if (model === "user") {
    facts.changes = ["passwordHash","emailVerifiedAt","pushToken","authVersion","termsAcceptedAt","deletionRequestedAt",
      "notifAssignments","notifDigest","notifEscalations","notificationPreview"].filter(k => Object.hasOwn(args.data ?? {},k));
  }
  const objectId = result.id ?? where?.id ?? result.taskId ?? where?.taskId;
  await record(tx, model + "." + operation, models[model], facts, {
    actor: model === "user" && operation === "create" ? result.id : undefined,
    objectRef: alias(model, objectId), circle: result.circleId ?? where?.circleId,
  });
  return result;
}

// Standalone writes get an interactive transaction. Reuse the caller's transaction
// for multi-step operations, including Serializable planner commands.
export function auditedClient(client, inTransaction = false) {
  const delegates = new Map();
  return new Proxy(client, {
    get(target, key) {
      if (key === "$transaction" && !inTransaction) {
        return (fn, options) => target.$transaction(tx => fn(auditedClient(tx, true)), options);
      }
      if (!Object.hasOwn(models, key)) return target[key];
      if (!delegates.has(key)) delegates.set(key, new Proxy(target[key], {
        get(delegate, method) {
          if (!writes.has(method)) return delegate[method];
          return args => inTransaction ? mutate(target, key, method, args)
            : target.$transaction(tx => mutate(tx, key, method, args));
        },
      }));
      return delegates.get(key);
    },
  });
}

export function installAudit(app, db) {
  app.decorate("recoverRevoke", (...args) => revokeWithRecovery(db, ...args));
  app.addHook("onRequest", (req, reply, next) => {
    reply.header("Cache-Control","private, no-store");
    const id = randomUUID();
    reply.header("X-Request-Id", id);
    context.run({ req, id }, next);
  });
  app.addHook("preHandler", async req => {
    const scope = context.getStore();
    if (!scope || !req.userId || !req.routeOptions.url?.startsWith("/circles/")) return;
    scope.circle = req.params.circleId ?? req.params.id;
    if (!scope.circle) return;
    const member = await db.circleMember.findUnique({
      where: { userId_circleId: { userId: req.userId, circleId: scope.circle } }, select: { role: true },
    });
    if (roles.has(member?.role)) scope.role = member.role;
  });
  app.addHook("onSend", async (req, reply, payload) => {
    const route = req.routeOptions.url;
    if (!route || route === "/health" || req.method === "OPTIONS") return payload;
    const status = reply.statusCode;
    const reading = req.method === "GET" || req.method === "HEAD";
    const outcome = status >= 500 ? "failed" : status >= 400 ? "denied" : "response";
    const category = status >= 400 || route.startsWith("/auth/") ? "security" : reading ? "read" : "access";
    const facts = { status };
    if (route === "/auth/social" && ["APPLE","GOOGLE","FACEBOOK"].includes(req.body?.provider)) {
      facts.provider = req.body.provider;
    }
    for (const name of ["id","memberId","taskId","receiverId","recipientId","appointmentId","commentId","inviteId"]) {
      if (req.params?.[name]) facts[name] = alias(name, req.params[name]);
    }
    try {
      await record(db, req.method + " " + route, category, facts, { outcome, source: "api" });
      return payload;
    } catch {
      req.log.error("Required audit receipt unavailable");
      // A committed mutation has its own transaction receipt. Do not induce
      // duplicate submissions or lose an already-issued deletion receipt.
      if (status >= 400 || status === 204 || (route === "/privacy/delete-account" && status === 202)) return payload;
      reply.removeHeader("location").removeHeader("content-length");
      reply.code(503).type("application/json");
      return JSON.stringify({ error: "Unable to verify this operation. Refresh before retrying." });
    }
  });
}

export async function expireEvidence(db, now = new Date()) {
  return db.$transaction(async tx => {
    const where = { expiresAt: { lte: now } };
    const audit = await tx.auditEntry.deleteMany({ where });
    const cases = await tx.deletionCase.deleteMany({ where: { ...where, status:"COMPLETE", accountId:null } });
    if (audit.count || cases.count) await record(tx,"evidence.expired","oversight",{ entries:audit.count, cases:cases.count });
    return { entries:audit.count, cases:cases.count };
  });
}

// A broken feed or audit sink must not prolong access. Recheck identity and
// authority in the same transaction as the revocation and its recovery row.
export async function revokeWithRecovery(db, actor, circle, member, recipient, grant) {
  await db.$transaction(async tx => {
    const admin = await tx.circleMember.findUnique({
      where:{userId_circleId:{userId:actor,circleId:circle}},include:{user:true},
    });
    if (admin?.role !== "ADMIN" || admin.user.deletionRequestedAt) throw new Error("Revocation authority changed");
    await tx.careRecipientAccess.update({
      where: { id:grant.id, revokedAt:null, memberId:member, recipientId:recipient, grantedAt:grant.grantedAt },
      data: { revokedAt:new Date() },
    });
    await tx.auditRecovery.create({ select:{id:true}, data:{
      requestId: context.getStore()?.id ?? randomUUID(),
      actorRef:alias("user",actor), circleRef:alias("careCircle",circle),
      grantRef:alias("careRecipientAccess",grant.id), memberRef:alias("circleMember",member),
      subjectRef:alias("careRecipient",recipient),
    } });
  }, {isolationLevel:"Serializable"});
}

export async function recoverRevocations(db) {
  const pending = await db.auditRecovery.findMany({orderBy:{recordedAt:"asc"},take:100});
  for (const row of pending) {
    await db.$transaction(async tx => {
      const claim = await tx.auditRecovery.deleteMany({where:{id:row.id}});
      if (claim.count !== 1) return;
      await tx.auditEntry.create({ select:{id:true}, data:{
        requestId:row.requestId, recordedAt:row.recordedAt, actorRef:row.actorRef,
        actorRole:"ADMIN", circleRef:row.circleRef, objectRef:row.grantRef,
        action:"careRecipientAccess.update", category:"access", source:"recovery", outcome:"success",
        facts:{active:false, before:{active:true}, memberId:row.memberRef, recipientId:row.subjectRef},
        expiresAt:new Date(row.recordedAt.getTime()+days.access*86400000),
      } });
    });
  }
}
