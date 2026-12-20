import test from "node:test";
import assert from "node:assert/strict";
import appointments from "../src/routes/appointments.js";

const owner = { id: "m1", circleId: "c", userId: "admin", role: "ADMIN" };
const helper = { id: "m2", circleId: "c", userId: "helper", role: "MEMBER", user: { name: "Sam" } };
const other = { id: "m3", circleId: "c", userId: "other", role: "ADMIN", user: { name: "Alex" } };
const grantDate = "2027-01-01T00:00:00.000Z";
const task = { id: "t", circleId: "c", recipientId: "dad", assigneeId: "helper", creatorId: "admin" };
const input = {
  recipientId: "dad", title: "Friday trip", startsAt: "2027-01-08T04:30:00Z",
  timeZone: "Asia/Kolkata", needs: ["Return ride"], audienceIds: ["helper"], taskIds: ["t"],
};

async function fixture() {
  const recipient = {
    id: "dad", circleId: "c", activationStatus: "PROXY_ACTIVE",
    accessGrants: [{ id: "g", memberId: helper.id, grantedAt: new Date(grantDate) }],
  };
  const row = {
    ...input, creator: owner, recipient, version: 1, id: "e",
    viewers: [{ member: helper, grantStamp: "g/" + grantDate }],
    links: [{ task }],
  };
  const tx = {
    circleMember: {
      findUnique: async ({ where }) => [owner, helper, other].find(m => m.userId === where.userId_circleId.userId),
      findMany: async () => [owner, helper, other],
    },
    careRecipient: { findFirst: async ({ where }) => where.id === recipient.id ? recipient : null },
    careEvent: {
      findFirst: async ({ where }) => where.creatorMemberId === owner.id ? row : null,
      findMany: async () => [row],
      create: async ({ data }) => { tx.created = data; return row; },
      update: async ({ data }) => { tx.updated = data; return row; },
      deleteMany: async ({ where }) => { tx.deleted = where; return { count: 1 }; },
    },
    task: { count: async ({ where }) => where.id.in.filter(id => id === task.id &&
      where.circleId === task.circleId && where.recipientId === task.recipientId && where.archivedAt === null).length },
  };
  const routes = {};
  await appointments({
    route({ method, url, handler }) { routes[url.endsWith("audience") ? "audience" : method] = handler; },
    db: { $transaction: async callback => callback(tx) },
  });
  async function call(method, userId = "admin", body) {
    const reply = {
      header() {}, code(status) { this.status = status; return this; }, send(value) { this.value = value; },
    };
    await routes[method]({
      method, userId, params: { id: "c", appointmentId: "e" }, query: { recipientId: "dad" }, body,
    }, reply);
    return reply;
  }
  return { call, tx, row };
}

test("private by default, authenticated creator explicitly selects active audience", async () => {
  const { call, tx } = await fixture();
  assert.equal((await call("GET", null)).status, 401);
  assert.equal((await call("POST", "helper", input)).status, 403);
  assert.deepEqual((await call("GET", "other")).value, []);
  assert.deepEqual((await call("audience")).value, [{ id: "helper", name: "Sam" }, { id: "other", name: "Alex" }]);
  const { audienceIds, ...privateInput } = input;
  assert.equal((await call("POST", "admin", privateInput)).status, 201);
  assert.equal(tx.created.viewers, undefined);
  assert.equal((await call("POST", "admin", input)).status, 201);
  assert.deepEqual(tx.created.viewers.create, [{ memberId: helper.id, grantStamp: "g/" + grantDate }]);
  assert.deepEqual(tx.created.links.create, [{ taskId: task.id }]);
  assert.equal(tx.created.startsAt.toISOString(), "2027-01-08T04:30:00.000Z");
});

test("linked tasks need independent visibility and needs remain private", async () => {
  const { call, row } = await fixture();
  row.links.push({ task: { ...task, id: "private", assigneeId: "admin" } },
    { task: { ...task, id: "moved", recipientId: "mum" } },
    { task: { ...task, id: "old", archivedAt: new Date() } });
  const viewer = (await call("GET", "helper")).value[0];
  assert.deepEqual(viewer.taskIds, ["t"]);
  assert.equal(viewer.canEdit, false);
  assert.deepEqual(viewer.needs, []);
  assert.deepEqual(viewer.audienceIds, []);
  assert.deepEqual((await call("GET")).value[0].taskIds, ["t", "private"]);
  assert.deepEqual((await call("GET")).value[0].needs, ["Return ride"]);
});

test("revocation and later regrant do not restore a prior share", async () => {
  const { call, row } = await fixture();
  const grant = row.recipient.accessGrants[0];
  grant.revokedAt = new Date();
  assert.deepEqual((await call("GET", "helper")).value, []);
  assert.equal((await call("POST", "admin", input)).status, 409);
  grant.revokedAt = null;
  grant.grantedAt = new Date("2027-01-02");
  assert.deepEqual((await call("GET", "helper")).value, []);
  assert.deepEqual((await call("GET")).value[0].audienceIds, []);
});

test("reject ambiguous wall times, missing identity, mismatched links and inactive receiver", async () => {
  const { call, row } = await fixture();
  for (const invalid of [
    { timeZone: "Invalid/Zone" }, { startsAt: "2027-10-31T02:30:00" },
    { startsAt: "2027-02-30T00:00:00Z" }, { recipientId: "" }, { taskIds: ["t", "t"] },
  ]) assert.equal((await call("POST", "admin", { ...input, ...invalid })).status, 400);
  assert.equal((await call("POST", "admin", { ...input, taskIds: ["wrong"] })).status, 409);
  row.recipient.activationStatus = "DRAFT";
  assert.equal((await call("POST", "admin", input)).status, 409);
  assert.deepEqual((await call("GET")).value, []);
});

test("optimistic edits and deletion never update linked tasks", async () => {
  const { call, tx } = await fixture();
  assert.equal((await call("DELETE", "other", { version: 1 })).status, 404);
  assert.equal((await call("DELETE", "admin", { version: 2 })).status, 409);
  assert.equal((await call("PATCH", "admin", { version: 2, title: "New" })).status, 409);
  assert.equal((await call("PATCH", "admin", { version: 1, title: "New" })).status, 200);
  assert.deepEqual(tx.updated, { title: "New", version: { increment: 1 } });
  assert.equal((await call("DELETE", "admin", { version: 1 })).status, 200);
  assert.deepEqual(tx.deleted, { id: "e", version: 1 });
  tx.careEvent.update = async () => { throw Object.assign(new Error(), { code: "P2034" }); };
  assert.equal((await call("PATCH", "admin", { version: 1, title: "New" })).status, 409);
});
