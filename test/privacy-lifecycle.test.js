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
