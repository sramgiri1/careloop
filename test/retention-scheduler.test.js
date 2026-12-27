import test from "node:test";
import assert from "node:assert/strict";
import { purgeExpiredResetCodesJob } from "../src/scheduler/index.js";

test("hourly reset-code job reports only a deletion count", async () => {
  const logs = [];
  const db = {
    passwordResetCode: {
      deleteMany: async () => ({ count: 3 }),
    },
  };
  const logger = {
    info(payload, message) {
      logs.push({ payload, message });
    },
  };
  const result = await purgeExpiredResetCodesJob(db, logger, new Date("2026-12-27T12:00:00Z"));
  assert.deepEqual(result, { deleted: 3 });
  assert.equal(logs.length, 1);
  assert.equal(logs[0].payload.deleted, 3);
  assert.equal(logs[0].message, "Expired reset codes purged");
  const serialized = JSON.stringify(logs);
  assert.ok(!serialized.includes("reset-code-secret"));
  assert.ok(!serialized.includes("@"));
  assert.ok(!serialized.includes("hash"));
});

test("hourly reset-code job propagates database failures", async () => {
  const db = {
    passwordResetCode: {
      deleteMany: async () => { throw new Error("database unavailable"); },
    },
  };
  await assert.rejects(
    () => purgeExpiredResetCodesJob(db, { info() {} }),
    /database unavailable/,
  );
});
