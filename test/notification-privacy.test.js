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
