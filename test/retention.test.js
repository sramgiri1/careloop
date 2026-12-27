import test from "node:test";
import assert from "node:assert/strict";
import { purgeExpiredResetCodes } from "../src/lib/retention.js";

function memoryDb(rows) {
  return {
    passwordResetCode: {
      deleteMany: async ({ where }) => {
        const before = rows.length;
        for (let i = rows.length - 1; i >= 0; i -= 1) {
          const row = rows[i];
          const expired = where.OR.some(clause => clause.expiresAt && row.expiresAt < clause.expiresAt.lt);
          const consumed = where.OR.some(clause => clause.consumedAt && row.consumedAt !== null);
          if (expired || consumed) rows.splice(i, 1);
        }
        return { count: before - rows.length };
      },
    },
    rows,
  };
}

test("purge removes expired and consumed reset codes and keeps active ones", async () => {
  const now = new Date("2026-12-27T12:00:00Z");
  const rows = [
    { id: "expired", expiresAt: new Date("2026-12-27T11:00:00Z"), consumedAt: null },
    { id: "consumed", expiresAt: new Date("2026-12-27T13:00:00Z"), consumedAt: new Date("2026-12-27T11:30:00Z") },
    { id: "active", expiresAt: new Date("2026-12-27T12:10:00Z"), consumedAt: null },
  ];
  const db = memoryDb(rows);
  const result = await purgeExpiredResetCodes(db, now);
  assert.equal(result.deleted, 2);
  assert.deepEqual(rows.map(row => row.id), ["active"]);
});

test("expiration boundary keeps a code that expires at the current instant", async () => {
  const now = new Date("2026-12-27T12:00:00Z");
  const rows = [
    { id: "boundary", expiresAt: new Date("2026-12-27T12:00:00Z"), consumedAt: null },
    { id: "just-expired", expiresAt: new Date("2026-12-27T11:59:59Z"), consumedAt: null },
  ];
  const db = memoryDb(rows);
  const result = await purgeExpiredResetCodes(db, now);
  assert.equal(result.deleted, 1);
  assert.deepEqual(rows.map(row => row.id), ["boundary"]);
});

test("repeated execution is safe and a second pass deletes nothing", async () => {
  const now = new Date("2026-12-27T12:00:00Z");
  const rows = [
    { id: "expired", expiresAt: new Date("2026-12-27T11:00:00Z"), consumedAt: null },
    { id: "active", expiresAt: new Date("2026-12-27T12:10:00Z"), consumedAt: null },
  ];
  const db = memoryDb(rows);
  assert.equal((await purgeExpiredResetCodes(db, now)).deleted, 1);
  assert.equal((await purgeExpiredResetCodes(db, now)).deleted, 0);
  assert.deepEqual(rows.map(row => row.id), ["active"]);
});

test("database failures propagate and do not report a successful purge", async () => {
  const db = {
    passwordResetCode: {
      deleteMany: async () => { throw new Error("database unavailable"); },
    },
  };
  await assert.rejects(() => purgeExpiredResetCodes(db), /database unavailable/);
});

test("concurrent purge calls do not invent deletions", async () => {
  let calls = 0;
  const db = {
    passwordResetCode: {
      deleteMany: async () => {
        calls += 1;
        return { count: calls === 1 ? 2 : 0 };
      },
    },
  };
  const [first, second] = await Promise.all([
    purgeExpiredResetCodes(db),
    purgeExpiredResetCodes(db),
  ]);
  assert.equal(first.deleted + second.deleted, 2);
  assert.equal(calls, 2);
});

test("purge is safe when nothing matches", async () => {
  const db = {
    passwordResetCode: { deleteMany: async () => ({ count: 0 }) },
  };
  assert.deepEqual(await purgeExpiredResetCodes(db), { deleted: 0 });
});
