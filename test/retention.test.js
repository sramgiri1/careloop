import test from "node:test";
import assert from "node:assert/strict";
import { purgeExpiredResetCodes } from "../src/lib/retention.js";

test("purge removes expired and consumed reset codes and keeps active ones", async () => {
  const now = new Date("2026-12-27T12:00:00Z");
  const rows = [
    { id: "expired", expiresAt: new Date("2026-12-27T11:00:00Z"), consumedAt: null },
    { id: "consumed", expiresAt: new Date("2026-12-27T13:00:00Z"), consumedAt: new Date("2026-12-27T11:30:00Z") },
    { id: "active", expiresAt: new Date("2026-12-27T12:10:00Z"), consumedAt: null },
  ];
  const db = {
    passwordResetCode: {
      deleteMany: async ({ where }) => {
        const before = rows.length;
        for (let i = rows.length - 1; i >= 0; i -= 1) {
          const row = rows[i];
          const expired = row.expiresAt < now;
          const consumed = row.consumedAt !== null;
          const match = where.OR.some(clause =>
            (clause.expiresAt && expired) || (clause.consumedAt && consumed));
          if (match) rows.splice(i, 1);
        }
        return { count: before - rows.length };
      },
    },
  };
  const result = await purgeExpiredResetCodes(db, now);
  assert.equal(result.deleted, 2);
  assert.deepEqual(rows.map(row => row.id), ["active"]);
});

test("purge is safe when nothing matches", async () => {
  const db = {
    passwordResetCode: { deleteMany: async () => ({ count: 0 }) },
  };
  assert.deepEqual(await purgeExpiredResetCodes(db), { deleted: 0 });
});
