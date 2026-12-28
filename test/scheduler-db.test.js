import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { PrismaClient } from "@prisma/client";
import { auditedClient } from "../src/lib/audit.js";
import { processDigests, processRecurringOccurrences, processTaskArchiving, failStaleReminders } from "../src/scheduler/index.js";

if (process.env.NODE_ENV === "test" && process.env.RUN_PLANNER_DB_TESTS === "1") {
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  async function fixture(t) {
    const raw = new PrismaClient();
    const db = auditedClient(raw);
    const userId = randomUUID(), circleId = randomUUID();
    t.after(async () => {
      try {
        await raw.careCircle.deleteMany({where:{id:circleId}});
        await raw.user.deleteMany({where:{id:userId}});
      } finally { await raw.$disconnect(); }
    });
    await raw.user.create({data:{id:userId, email:userId+"@example.invalid", name:"Test", timezone:"UTC"}});
    await raw.careCircle.create({data:{id:circleId, name:"Synthetic", recipientName:"Test",
      members:{create:{userId,role:"ADMIN"}}}});
    const { id:recipientId } = await raw.careRecipient.create({data:{circleId, name:"Test", isPrimary:true}});
    return {db, userId, circleId, recipientId};
  }

  test("PostgreSQL: recurring workers retain the receiver and create one reminder per occurrence", async t => {
    const {db, userId, circleId, recipientId} = await fixture(t);
    const seriesId = randomUUID();
    await db.task.create({data:{seriesId, circleId, recipientId, creatorId:userId, title:"Synthetic",
      dueAt:new Date(Date.now()-60000), recurrenceFrequency:"DAILY", recurrenceInterval:1}});
    await Promise.all([processRecurringOccurrences(db), processRecurringOccurrences(db)]);
    await processRecurringOccurrences(db);
    const tasks = await db.task.findMany({where:{seriesId}, orderBy:{dueAt:"asc"}, include:{reminders:true}});
    assert.equal(tasks.length,2);
    assert.equal(tasks[1].recipientId,recipientId);
    assert.equal(tasks[1].reminders.length,1);
    const id = tasks[1].reminders[0].id;
    await db.reminder.update({where:{id}, data:{status:"PROCESSING", processingStartedAt:new Date()}});
    assert.equal((await failStaleReminders(db)).count,0);
    await db.reminder.update({where:{id}, data:{processingStartedAt:new Date(0)}});
    const failures = await Promise.all([failStaleReminders(db), failStaleReminders(db)]);
    assert.equal(failures[0].count + failures[1].count,1);
    assert.equal((await db.reminder.findUnique({where:{id}})).status,"FAILED");
    await db.task.update({where:{id:tasks[0].id}, data:{status:"DONE",completedAt:new Date(0)}});
    await Promise.all([processTaskArchiving(db), processTaskArchiving(db)]);
    const archived = () => db.task.findUnique({where:{id:tasks[0].id}});
    const first = await archived();
    assert.ok(first.archivedAt);
    await processTaskArchiving(db);
    assert.deepEqual((await archived()).archivedAt,first.archivedAt);
  });

  test("PostgreSQL: one digest claim, stable retry key after failure, no replay after success", async t => {
    const {db, userId, circleId, recipientId} = await fixture(t);
    const member = await db.circleMember.update({
      where:{userId_circleId:{userId,circleId}}, data:{role:"MEMBER"},
    });
    const grant = await db.careRecipientAccess.create({data:{memberId:member.id,recipientId}});
    const other = await db.careRecipient.create({data:{circleId, name:"Other"}});
    await db.task.createMany({data:[recipientId, other.id].map(id => ({
      title:"Synthetic", recipientId:id, circleId, creatorId:userId, assigneeId:userId, dueAt:new Date(0),
    }))});
    const at = new Date("2030-01-01T18:00:00Z");
    const requests = [], bodies = [];
    process.env.RESEND_API_KEY = "synthetic";
    t.mock.method(globalThis, "fetch", async (_, options) => {
      bodies.push(JSON.parse(options.body).html);
      requests.push(new Headers(options.headers).get("Idempotency-Key"));
      if (requests.length === 1) throw new Error("Simulated network loss");
      return Response.json({id:"synthetic"});
    });
    const overlap = () => Promise.all([processDigests(db, at), processDigests(db, at)]);
    await overlap();
    await overlap();
    assert.equal(requests.length,1);
    assert.match(bodies[0], /Upcoming or overdue tasks · 1<br>Overdue · 1/);
    await db.careRecipientAccess.update({where:{id:grant.id},data:{revokedAt:new Date()}});
    const claim = await db.digestLog.findFirstOrThrow({where:{userId}});
    assert.ok(claim.processingStartedAt);
    await db.digestLog.update({where:{id:claim.id}, data:{processingStartedAt:new Date(0)}});
    await overlap();
    await overlap();
    assert.match(bodies[1], /Upcoming or overdue tasks · 0<br>Overdue · 0/);
    assert.deepEqual(requests,["digest/"+claim.id,"digest/"+claim.id]);
    const receipt = await db.digestLog.findUniqueOrThrow({where:{id:claim.id}});
    assert.equal(receipt.processingStartedAt,null);
    assert.equal(receipt.messageId,"synthetic");
    assert.equal(await db.event.count({where:{circleId,type:"DIGEST_SENT"}}),1);
  });
}
