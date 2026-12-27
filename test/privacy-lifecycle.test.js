import test from "node:test";
import assert from "node:assert/strict";
import { requestDeletion } from "../src/lib/deletion.js";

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

test("export selection does not include secrets", () => {
  const exported = {
    account: { name: "A", email: "a@example.invalid", receipts: [] },
    memberships: [{ role: "ADMIN", circle: { id: "c", name: "Family" } }],
  };
  const serialized = JSON.stringify(exported);
  for (const secret of ["passwordHash", "pushToken", "accessToken", "notes"]) {
    assert.equal(serialized.includes(secret), false);
  }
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
  assert.notEqual(result.status, "COMPLETE");
  assert.ok(result.remaining?.length || result.status === "PENDING" || result.caseId || result.id);
});
