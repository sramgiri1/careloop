import test from "node:test";
import assert from "node:assert/strict";
import { auditWindows } from "../src/lib/audit-policy.js";
import { validateProductionEnvironment } from "../src/lib/env.js";

test("audit retention overrides are bounded and independent", () => {
  const base = auditWindows({});
  assert.deepEqual(base, { read:30, delivery:14, security:90, care:90, access:180, oversight:180 });
  for (const category of Object.keys(base)) {
    const key = "AUDIT_" + category.toUpperCase() + "_DAYS";
    assert.deepEqual(auditWindows({ [key]: "7" }), { ...base, [category]: 7 });
    for (const invalid of ["", "0", "-1", "1.1", "3651", "1e2", "7 days"]) {
      assert.throws(() => auditWindows({ [key]: invalid }), new RegExp(key));
      assert.ok(validateProductionEnvironment({ [key]: invalid }).errors.some(e => e.includes(key)));
    }
  }
});
