import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { deliverTaskNotification, sendDailyDigest } from "../src/lib/push.js";

test("mail uses minimal content and never counts a rejected message as accepted", async t => {
  const prior = { ...process.env };
  t.after(() => {
    for (const key of ["RESEND_API_KEY", "AUDIT_REFERENCE_KEY"]) {
      if (prior[key] === undefined) delete process.env[key];
      else process.env[key] = prior[key];
    }
  });
  process.env.RESEND_API_KEY = randomUUID();
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  const privateValue = randomUUID();
  const recipients = [];
  let rejected = false;
  t.mock.method(globalThis, "fetch", async (_, options) => {
    recipients.push(JSON.parse(options.body));
    if (rejected) return Response.json({ name:"validation_error", message:privateValue }, {status:422});
    return Response.json({id:randomUUID()});
  });
  const user = {id:"member", email:"synthetic@example.invalid", name:privateValue, notificationPreview:"detailed"};
  const task = {id:"t",circleId:"c",recipientId:"r",title:privateValue,circle:{name:privateValue}};
  const audit = [];
  const db = {
    user:{findUnique:async () => user},
    circleMember:{findUnique:async () => ({role:"ADMIN",circleId:"c"})},
    careRecipient:{findFirst:async () => ({id:"r",circleId:"c"})},
    auditEntry:{create:async ({data}) => audit.push(data)},
  };
  const send = () => deliverTaskNotification({db,task,userId:user.id,type:"assignment"});
  assert.equal((await send()).delivered,true);
  assert.equal(audit.at(-1).outcome,"provider_accepted");
  await sendDailyDigest({user,dueToday:[task],overdue:[],completedToday:[]});
  rejected = true;
  const result = await send();
  assert.equal(result.delivered,false);
  assert.equal(audit.at(-1).outcome,"failed");
  assert.equal(recipients.length,3);
  assert.ok(!JSON.stringify([recipients,audit,result]).includes(privateValue));
  assert.ok(!JSON.stringify(audit).includes(user.email));
});

test("a revoked access reminder is canceled without a sent event or escalation", async () => {
  const { processPendingReminders } = await import("../src/scheduler/index.js");
  const reminder = {id:"r",taskId:"t",task:{id:"t",circleId:"c",assigneeId:"u",recipientId:"p"}};
  const writes = [];
  const priorKey = process.env.AUDIT_REFERENCE_KEY;
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  try {
    await processPendingReminders({
      reminder:{
        findMany: async () => [reminder],
        updateMany: async () => ({count:1}),
        update: async ({data}) => Object.assign(reminder,data),
      },
      user:{ findUnique: async () => ({id:"u"}) },
      circleMember:{ findUnique: async () => null },
      event:{ create: async () => writes.push("feed") },
      auditEntry:{ create: async ({data}) => writes.push(data.action) },
    });
    assert.equal(reminder.status,"CANCELLED");
    assert.equal(reminder.sentAt,null);
    assert.equal(reminder.escalationDueAt,null);
    assert.deepEqual(writes,["notification.suppressed"]);
  } finally {
    if (priorKey === undefined) delete process.env.AUDIT_REFERENCE_KEY;
    else process.env.AUDIT_REFERENCE_KEY = priorKey;
  }
});

test("private and balanced previews redact task titles and names from push alerts", async () => {
  const { taskPushPayload } = await import("../src/lib/push.js");
  const secret = "synthetic-care-detail-" + randomUUID();
  const task = {
    id: "task-1",
    circleId: "circle-1",
    recipientId: "receiver-1",
    title: secret,
    assigneeId: "member-1",
    dueAt: new Date().toISOString(),
  };
  for (const mode of ["private", "balanced"]) {
    const user = { id: "member-1", notificationPreview: mode };
    const payload = taskPushPayload(user, user.id, task, "assignment");
    const serialized = JSON.stringify(payload.aps.alert);
    assert.ok(!serialized.includes(secret), `${mode} alert must not include the task title`);
    assert.equal(payload.aps.alert.body, "Open CareLoop to review an update.");
    assert.notEqual(payload.aps.category, "CARE_DUE");
    assert.notEqual(payload.aps.category, "CARE_TASK");
  }
  const detailed = taskPushPayload(
    { id: "member-1", notificationPreview: "detailed" },
    "member-1",
    task,
    "assignment",
  );
  assert.ok(JSON.stringify(detailed.aps.alert).includes(secret));
  assert.equal(detailed.aps.category, "CARE_DUE");
});

test("email fallback never includes task titles even when preview is detailed", async () => {
  const prior = { ...process.env };
  process.env.RESEND_API_KEY = randomUUID();
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  const secret = "email-secret-" + randomUUID();
  const sent = [];
  const fetchMock = async (_, options) => {
    sent.push(JSON.parse(options.body));
    return Response.json({ id: randomUUID() });
  };
  const originalFetch = globalThis.fetch;
  globalThis.fetch = fetchMock;
  try {
    const user = {
      id: "member",
      email: "synthetic@example.invalid",
      name: secret,
      notificationPreview: "detailed",
      pushToken: null,
    };
    const task = { id: "t", circleId: "c", recipientId: "r", title: secret, assigneeId: user.id };
    const db = {
      user: { findUnique: async () => user },
      circleMember: { findUnique: async () => ({ role: "ADMIN", circleId: "c" }) },
      careRecipient: { findFirst: async () => ({ id: "r", circleId: "c" }) },
      auditEntry: { create: async () => {} },
    };
    const result = await deliverTaskNotification({ db, task, userId: user.id, type: "assignment" });
    assert.equal(result.delivered, true);
    assert.equal(result.channel, "EMAIL");
    assert.equal(sent.length, 1);
    assert.ok(!JSON.stringify(sent[0]).includes(secret));
    assert.equal(sent[0].subject, "CareLoop update");
  } finally {
    globalThis.fetch = originalFetch;
    for (const key of ["RESEND_API_KEY", "AUDIT_REFERENCE_KEY"]) {
      if (prior[key] === undefined) delete process.env[key];
      else process.env[key] = prior[key];
    }
  }
});

test("deletion-requested accounts suppress notifications without leaking details", async () => {
  process.env.AUDIT_REFERENCE_KEY = process.env.AUDIT_REFERENCE_KEY || randomUUID();
  const secret = "deleted-user-" + randomUUID();
  const audit = [];
  const db = {
    user: { findUnique: async () => ({ id: "u", deletionRequestedAt: new Date(), name: secret }) },
    auditEntry: { create: async ({ data }) => audit.push(data) },
  };
  const task = { id: "t", circleId: "c", title: secret };
  const result = await deliverTaskNotification({ db, task, userId: "u", type: "assignment" });
  assert.equal(result.delivered, false);
  assert.equal(result.reason, "user_not_found");
  assert.equal(audit.length, 0);
  assert.ok(!JSON.stringify(result).includes(secret));
});

test("password and deletion markers are not returned on a sanitized account", async () => {
  const { sanitizeUser } = await import("../src/lib/auth.js");
  const secret = "hash-" + randomUUID();
  const safe = sanitizeUser({
    id: "u",
    email: "synthetic@example.invalid",
    passwordHash: secret,
    deletionRequestedAt: new Date(),
    name: "Synthetic",
  });
  assert.equal(safe.passwordHash, undefined);
  assert.equal(safe.deletionRequestedAt, undefined);
  assert.ok(!JSON.stringify(safe).includes(secret));
});
