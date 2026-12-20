import test from "node:test";
import assert from "node:assert/strict";
import handoffs from "../src/routes/handoffs.js";

const expiry = () => new Date(Date.now() + 60000).toISOString();
async function fixture() {
  const task = {
    id: "task", circleId: "circle", recipientId: "dad", creatorId: "sam", assigneeId: "admin",
    status: "PENDING", archivedAt: null, completedAt: null, recurrenceFrequency: "NONE",
    updatedAt: new Date(1),
  };
  const members = ["admin", "sam", "other", "viewer", "dad"].map(userId => ({
    id: userId, userId, circleId: "circle", user: { name: userId },
    role: userId === "admin" || userId === "other" ? "ADMIN" : userId === "dad" ? "RECIPIENT" : "MEMBER",
  }));
  const receiver = { id: "dad", receiverUserId: "dad", activationStatus: "ACTIVE",
    circleId: "circle", accessGrants: ["sam", "viewer"].map(memberId =>
      ({ id: memberId, memberId, recipientId: "dad", updatedAt: new Date(1) })) };
  let row = null;
  // Minimal transactional adapter. Actual PostgreSQL locking is a separate integration check.
  const read = () => ({ ...task, handoff: row });
  const tx = {
    circleMember: {
      findUnique: ({ where }) => members.find(m => m.userId === where.userId_circleId.userId),
      findMany: () => members,
    },
    careRecipient: { findMany: () => [receiver] },
    task: {
      findFirst: read,
      findUnique: read,
      updateMany({ where, data }) {
        if (!Object.entries(where).every(([k,v]) => task[k] === v)) return { count: 0 };
        Object.assign(task, data, { updatedAt: new Date() });
        return { count: 1 };
      },
    },
    taskHandoff: {
      create({ data }) {
        if (row) throw Object.assign(new Error("duplicate"), { code: "P2002" });
        row = data;
      },
      updateMany({ where, data }) {
        if (row.revision !== where.revision) return { count: 0 };
        row = { ...row, ...data };
        return { count: 1 };
      },
      findMany: () => row ? [{ ...row, task }] : [],
    },
  };
  const routes = {};
  await handoffs({
    get(path, fn) { routes[path.endsWith("alerts") ? "alerts" : "get"] = fn; },
    post(path, fn) { routes.post = fn; },
    db: { $transaction: (fn, options) => {
      assert.equal(options.isolationLevel, "Serializable");
      return fn(tx);
    } },
  });
  const invoke = (route, userId, body) => routes[route]({
    userId, params: { id: "circle", taskId: "task" }, body,
  }, { header() {} });
  const get = id => invoke("get", id);
  const alerts = id => invoke("alerts", id);
  const send = (id, body) => invoke("post", id, body);
  const act = async (id, action, extra = {}) => {
    const { version, pendingID } = await get(id);
    return send(id, { version, action, pendingID, ...extra });
  };
  const offer = () => act("admin", "offer", { helperId: "sam", expiresAt: expiry() });
  return { get, send, alerts, act, offer, task, receiver, row: () => row };
}

test("request requires existing visibility and eligibility, and never transfers on send", async () => {
  const f = await fixture();
  const { candidates } = await f.get("admin");
  assert.deepEqual(candidates.map(c => c.id), ["other", "sam"]);
  for (const helperId of ["viewer", "dad", "admin"]) {
    await assert.rejects(f.act("admin", "offer", { helperId, expiresAt: expiry() }), { statusCode: 409 });
  }
  await assert.rejects(f.get("viewer"), { statusCode: 404 });
  await assert.rejects(f.get("dad"), { statusCode: 404 });
  await assert.rejects(f.act("admin", "offer", { helperId: "sam", expiresAt: new Date(1).toISOString() }),
    { statusCode: 400 });
  const pending = await f.offer();
  assert.ok(pending.pendingID);
  assert.equal(f.task.assigneeId, "admin");
  assert.equal((await f.get("other")).pendingID, null);
  assert.deepEqual(await f.alerts("sam"), [{ taskId: "task", kind: "request" }]);
  assert.deepEqual(await f.alerts("admin"), [{ taskId: "task", kind: "pending" }]);
  assert.deepEqual(await f.alerts("other"), []);
});

test("single CAS winner and stale retry cannot transfer ownership twice", async () => {
  const f = await fixture();
  await f.offer();
  const { version, pendingID } = await f.get("sam");
  const body = { version, pendingID, action: "accept" };
  await assert.rejects(f.send("other", body), { statusCode: 409 });
  const attempts = await Promise.allSettled([f.send("sam", body), f.send("sam", body)]);
  assert.equal(attempts.filter(r => r.status === "fulfilled").length, 1);
  assert.equal(attempts.find(r => r.status === "rejected").reason.statusCode, 409);
  await assert.rejects(f.send("sam", body), { statusCode: 409 });
  assert.equal(f.task.assigneeId, "sam");
  assert.deepEqual(await f.alerts("admin"), [{ taskId: "task", kind: "accepted" }]);
  assert.deepEqual(await f.alerts("sam"), []);
});

test("decline and cancellation leave the assignee untouched and remove in-app alerts", async () => {
  const f = await fixture();
  for (const [id, action] of [["sam", "decline"], ["admin", "cancel"]]) {
    await f.offer();
    await f.act(id, action);
    assert.equal(f.task.assigneeId, "admin");
    assert.deepEqual(await f.alerts("admin"), []);
    assert.deepEqual(await f.alerts("sam"), []);
  }
});

test("edits, reassignment, expiry, completion and revoked or reissued access invalidate offers", async () => {
  for (const invalidate of [
    f => { f.task.updatedAt = new Date(2); },
    f => { f.task.assigneeId = "other"; },
    f => { f.row().expiresAt = new Date(0); },
    f => { f.task.status = "DONE"; },
    f => { f.receiver.accessGrants = []; },
    f => { f.receiver.accessGrants[0].updatedAt = new Date(2); },
  ]) {
    const f = await fixture();
    await f.offer();
    const { version, pendingID } = await f.get("sam");
    invalidate(f);
    await assert.rejects(f.send("sam", { version, pendingID, action: "accept" }),
      err => [404,409].includes(err.statusCode));
    assert.notEqual(f.task.assigneeId, "sam");
    assert.deepEqual(await f.alerts("sam"), []);
    assert.deepEqual(await f.alerts("admin"), []);
  }
});

test("release remains uncovered through reoffer, while cover and accepted requests resolve it", async () => {
  const f = await fixture();
  await f.act("admin", "release");
  assert.equal(f.task.assigneeId, "admin");
  assert.deepEqual(await f.alerts("other"), [{ taskId: "task", kind: "uncovered" }]);
  await f.act("admin", "cover");
  assert.deepEqual(await f.alerts("other"), []);
  await f.act("admin", "release");
  await f.offer();
  assert.equal((await f.get("sam")).uncovered, true);
  await f.act("sam", "accept");
  assert.equal((await f.get("sam")).uncovered, false);
  assert.deepEqual(await f.alerts("other"), []);
  await f.act("sam", "release");
  assert.deepEqual(await f.alerts("admin"), [{ taskId: "task", kind: "uncovered" }]);
});

test("legacy recurring tasks cannot propagate a temporary handoff", async () => {
  const f = await fixture();
  f.task.recurrenceFrequency = "WEEKLY";
  assert.deepEqual((await f.get("admin")).actions, []);
  await assert.rejects(f.offer(), { statusCode: 409 });
});

// Gated to a disposable database. All fixtures use a random namespace.
// Fastify's auth boundary is stubbed here. No real users or push tokens.
if (process.env.RUN_PLANNER_DB_TESTS === "1" && process.env.NODE_ENV === "test") {
  test("PostgreSQL: concurrent acceptance, grant invalidation, single alert and cascade", async t => {
    const { randomUUID } = await import("node:crypto");
    const { PrismaClient } = await import("@prisma/client");
    const { default: Fastify } = await import("fastify");
    const db = new PrismaClient();
    const app = Fastify();
    const namespace = randomUUID();
    const [a, b, c] = ["organizer", "helper", "hidden"].map(user => user + namespace);
    const circleId = "circle" + namespace;
    t.after(async () => {
      await app.close();
      try {
        await db.careCircle.deleteMany({ where: { id: circleId } });
        await db.user.deleteMany({ where: { id: { in: [a,b,c] } } });
      } finally {
        await db.$disconnect();
      }
    });
    app.decorate("db", db);
    app.addHook("onRequest", async req => { req.userId = req.headers["x-fixture-user"]; });
    await app.register(handoffs);
    await db.user.createMany({ data: [a,b,c].map(id => ({ id, name: id, email: id + "@example.invalid" })) });
    await db.careCircle.create({ data: {
      id: circleId, name: "Test family", recipientName: "Pat",
      members: { create: [a,b,c].map(userId => ({ userId, role: userId === a ? "ADMIN" : "MEMBER" })) },
    } });
    const receiver = await db.careRecipient.create({ data: {
      circleId, name: "Pat", activationStatus: "PROXY_ACTIVE",
    } });
    const helper = await db.circleMember.findUnique({ where: { userId_circleId: { circleId, userId: b } } });
    const grant = await db.careRecipientAccess.create({ data: {
      memberId: helper.id, recipientId: receiver.id,
    } });
    const task = await db.task.create({ data: {
      title: "Test pickup", circleId, assigneeId: a, creatorId: b, recipientId: receiver.id,
    } });
    const route = "/circles/" + circleId + "/tasks/" + task.id + "/handoff";
    const alerts = "/circles/" + circleId + "/handoff-alerts";
    const request = (user, payload, url = route) => app.inject({
      method: payload ? "POST" : "GET", url, headers: { "x-fixture-user": user }, payload,
    });
    const view = async (user, url) => {
      const res = await request(user, undefined, url);
      assert.equal(res.statusCode, 200, res.body);
      return res.json();
    };
    const offer = async () => {
      const { version } = await view(a);
      const res = await request(a, { version, action: "offer", helperId: b, expiresAt: expiry() });
      assert.equal(res.statusCode, 200, res.body);
      const helperView = await view(b);
      return { version: helperView.version, pendingID: helperView.pendingID, action: "accept" };
    };
    const stale = await offer();
    assert.deepEqual(await view(b, alerts), [{ taskId: task.id, kind: "request" }]);
    assert.deepEqual(await view(c, alerts), []);
    assert.equal((await request(c)).statusCode, 404);
    await db.careRecipientAccess.update({ where: { id: grant.id }, data: { revokedAt: new Date() } });
    assert.equal((await request(b, stale)).statusCode, 404);
    assert.deepEqual(await view(b, alerts), []);
    await db.careRecipientAccess.update({ where: { id: grant.id }, data: { revokedAt: null } });
    assert.equal((await request(b, stale)).statusCode, 409);
    const edited = await offer();
    await db.task.update({ where: { id: task.id }, data: { title: "Changed pickup" } });
    assert.equal((await request(b, edited)).statusCode, 409);
    const accept = await offer();
    const responses = await Promise.all([request(b, accept), request(b, accept)]);
    assert.deepEqual(responses.map(r => r.statusCode).sort(), [200,409], responses.map(r => r.body).join(", "));
    assert.equal((await db.task.findUnique({ where: { id: task.id } })).assigneeId, b);
    assert.deepEqual(await view(a, alerts), [{ taskId: task.id, kind: "accepted" }]);
    assert.deepEqual(await view(b, alerts), []);
    await db.task.delete({ where: { id: task.id } });
    assert.equal(await db.taskHandoff.count({ where: { taskId: task.id } }), 0);
  });
}
