import test from "node:test";
import assert from "node:assert/strict";
import Fastify from "fastify";
import privacy from "../src/routes/privacy.js";
import { requestDeletion, resolveTarget } from "../src/lib/deletion.js";

test("deletion request rejects a changed session before writing a case", async () => {
  let writes = 0;
  const db = {
    $transaction: async (fn) => fn(db),
    user: { findUnique: async () => ({ id: "u", authVersion: 2, deletionRequestedAt: null, identities: [], email: "a@example.invalid" }) },
    deletionCase: { create: async () => { writes += 1; return { id: "case" }; } },
  };
  await assert.rejects(() => requestDeletion(db, "u", 1), /Session changed/);
  assert.equal(writes, 0);
});

test("deletion request does not start a second case for an account already pending", async () => {
  const db = {
    $transaction: async (fn) => fn(db),
    user: { findUnique: async () => ({ id: "u", authVersion: 1, deletionRequestedAt: new Date(), identities: [], email: "a@example.invalid" }) },
  };
  await assert.rejects(() => requestDeletion(db, "u", 1), /Session changed/);
});

test("export route scopes the account, memberships and agreement fields, and requires recent authentication", async t => {
  const app = Fastify();
  t.after(() => app.close());
  let transactions = 0;
  const owner = "synthetic-current-user";
  const fixture = {
    name: "Fixture", email: "member@example.invalid", passwordHash: "sensitive",
    pushToken: "sensitive", notes: "sensitive", accessToken: "sensitive",
  };
  app.decorate("db", {
    $transaction: async callback => {
      transactions++;
      return callback({
        user: { findUniqueOrThrow: async ({ where, select }) => {
          assert.deepEqual(where, { id: owner });
          assert.deepEqual(Object.keys(select).sort(), [
            "createdAt", "email", "name", "notifAssignments", "notifDigest", "notifEscalations",
            "notificationPreview", "phone", "receipts", "timezone",
          ]);
          assert.deepEqual(select.receipts.select, { version:true, digest:true, acceptedAt:true, method:true });
          return Object.fromEntries(Object.entries(fixture).filter(([key]) => select[key]));
        } },
        circleMember: { findMany: async ({ where, select }) => {
          assert.deepEqual(where, { userId: owner });
          assert.deepEqual(select, { role:true, joinedAt:true, circle:{select:{id:true, name:true}} });
          return [{ role:"ADMIN", circle:{ id:"c", name:"Family" } }];
        } },
      });
    },
  });
  let issuedAt = Math.floor(Date.now() / 1000) - 301;
  app.addHook("onRequest", async req => {
    req.userId = owner;
    req.auth = { issuedAt };
  });
  await app.register(privacy);
  const request = () => app.inject({ method:"POST", url:"/privacy/export", payload:{ accountId:"someone-else" } });
  assert.equal((await request()).statusCode, 403);
  assert.equal(transactions, 0);
  issuedAt = Math.floor(Date.now() / 1000);
  const reply = await request();
  assert.equal(reply.statusCode, 200, reply.body);
  assert.equal(transactions, 1);
  assert.deepEqual(reply.json().account, { name:fixture.name, email:fixture.email });
  assert.deepEqual(reply.json().memberships[0].circle, { id:"c", name:"Family" });
  assert.ok(!reply.body.includes("sensitive"));
});

test("a deletion request result must not claim the account is already erased", async () => {
  const db = {
    $transaction: async (fn) => fn({
      user: {
        findUnique: async () => ({ id: "u", authVersion: 1, deletionRequestedAt: null, identities: [], email: "a@example.invalid" }),
        update: async () => ({ id: "u" }),
      },
      circleMember: { findMany: async () => [] },
      careRecipient: { findMany: async () => [], updateMany: async () => ({ count: 0 }) },
      task: { count: async () => 0 },
      deletionCase: { create: async ({ data }) => ({ id: "case-1", status: data.status, remaining: data.remaining }) },
      passwordResetCode: { deleteMany: async () => ({ count: 0 }) },
      invitation: { deleteMany: async () => ({ count: 0 }) },
      careRecipientAccess: { updateMany: async () => ({ count: 0 }) },
      taskHandoff: { deleteMany: async () => ({ count: 0 }) },
      digestLog: { deleteMany: async () => ({ count: 0 }) },
      auditEntry: { create: async () => ({}) },
    }),
  };
  const result = await requestDeletion(db, "u", 1);
  assert.deepEqual(result, { receipt: "case-1", status: "PENDING" });
});

test("database erasure blocks cascading loss of authored appointments after shared review", async () => {
  const tx = {
    deletionCase: { findUniqueOrThrow: async () => ({ accountId:"u", status:"PENDING", remaining:["DATABASE","RESPONSE"] }) },
    user: { findUniqueOrThrow: async () => ({ deletionRequestedAt:new Date() }) },
    circleMember: { findMany: async ({where}) => where.circleId
      ? [{ role:"ADMIN" }] : [{ id:"member", role:"MEMBER", circleId:"circle" }] },
    careRecipient: { count: async () => 0 },
    task: { count: async () => 0 },
    careEvent: { findFirst: async query => {
      assert.deepEqual(query, { where:{ creatorMemberId:{ in:["member"] } }, select:{ creatorMemberId:true } });
      return { creatorMemberId:"member" };
    } },
  };
  await assert.rejects(resolveTarget({ $transaction: fn => fn(tx) }, "case", "DATABASE", "operator", "evidence"),
    /Resolve authored appointments/);
});
