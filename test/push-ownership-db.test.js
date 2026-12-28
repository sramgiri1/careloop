import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { auditedClient } from "../src/lib/audit.js";

if (process.env.NODE_ENV === "test" && process.env.RUN_PLANNER_DB_TESTS === "1") {
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  test("PostgreSQL: a phone has one owner and task viewers never receive delivery tokens", async t => {
    const { PrismaClient } = await import("@prisma/client");
    const { default: Fastify } = await import("fastify");
    const db = new PrismaClient();
    const app = Fastify();
    const users = [randomUUID(), randomUUID()];
    const circleId = randomUUID();
    const token = randomUUID().replaceAll("-", "") + randomUUID().replaceAll("-", "");
    t.after(async () => {
      await app.close();
      try {
        await db.careCircle.deleteMany({where:{id:circleId}});
        await db.user.deleteMany({where:{id:{in:users}}});
      } finally { await db.$disconnect(); }
    });
    app.decorate("db", auditedClient(db));
    app.addHook("onRequest", async req => { req.userId = req.headers["x-user"]; });
    await app.register((await import("../src/routes/users.js")).default);
    await app.register((await import("../src/routes/tasks.js")).default);
    await db.user.createMany({data:users.map(id => ({
      id, email:id+"@example.invalid", name:"Fixture", notificationPreview:"detailed",
    }))});
    const claim = (id,pushToken) => app.inject({method:"PATCH",url:"/users/"+id+"/push-token",
      headers:{"x-user":id},payload:{pushToken}});
    const results = await Promise.all([claim(users[0], token), claim(users[1], token.toUpperCase())]);
    assert.deepEqual(results.map(r => r.statusCode), [200,200]);
    const rows = await db.user.findMany({where:{id:{in:users}}});
    assert.equal(rows.filter(row => row.pushToken === token).length, 1);
    assert.equal(rows.filter(row => row.pushToken === null).length, 1);
    assert.ok(rows.every(row => row.notificationPreview === "private"));
    const owner = rows.find(row => row.pushToken).id;
    const viewer = rows.find(row => !row.pushToken).id;
    await assert.rejects(db.user.update({where:{id:viewer},data:{pushToken:token}}), {code:"P2002"});
    await db.careCircle.create({data:{id:circleId,name:"Family",recipientName:"Fixture",
      members:{create:users.map(userId => ({userId,role:"ADMIN"}))}}});
    const {id:recipientId} = await db.careRecipient.create({data:{
      circleId,name:"Fixture",activationStatus:"PROXY_ACTIVE",isPrimary:true,
    }});
    const task = await db.task.create({data:{circleId,recipientId,creatorId:viewer,assigneeId:owner,title:"Fixture"}});
    for (const path of ["tasks","briefing/"+recipientId]) {
      const result = await app.inject({method:"GET",url:"/circles/"+circleId+"/"+path,headers:{"x-user":viewer}});
      assert.equal(result.statusCode,200);
      const body = result.json();
      const [visible] = body.tasks ?? body;
      assert.equal(visible.id,task.id);
      assert.equal(visible.assignee.id,owner);
      assert.ok(!result.body.includes(token) && !result.body.includes("pushToken"));
    }
  });
}
