import { test } from "node:test";
import assert from "node:assert/strict";
import { taskPushPayload } from "../src/lib/push.js";

async function preview(mode, type = "reminder", assigneeId = "u") {

  const task = { id: "t", circleId: "c", title: "Sensitive title", dueAt: new Date(), assigneeId };
  return taskPushPayload({ notificationPreview: mode }, "u", task, type, "Private name");
}
test("private and balanced pushes omit names and task details", async () => {
  for (const mode of [undefined, "private", "balanced", "unknown"]) {
    const payload = await preview(mode, "recipientCompletedTask");
    assert.equal(payload.aps.category, "CARE_VIEW");
    assert.doesNotMatch(JSON.stringify(payload), /Sensitive title|Private name/);
    assert.equal(payload.aps["thread-id"], "c");
  }
});
test("only assigned detailed open reminders advertise completion and snooze", async () => {
  assert.equal((await preview("detailed")).aps.category, "CARE_DUE");
  assert.equal((await preview("private")).aps.category, "CARE_VIEW");
  assert.equal((await preview("detailed", "reminder", "other")).aps.category, "CARE_VIEW");
  assert.equal((await preview("detailed", "recipientCompletedTask")).aps.category, "CARE_VIEW");
});
