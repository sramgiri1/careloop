import { expireEvidence, recoverRevocations } from "../lib/audit.js";
import { purgeExpiredResetCodes } from "../lib/retention.js";
import cron from "node-cron";
import { logEvent } from "../lib/roles.js";
import { sendDailyDigest, sendReminderNotifications } from "../lib/push.js";
import { randomUUID } from "node:crypto";
import { lockRecurringSeries, isRecurringTask, nextDueAtForTask } from "../lib/recurrence.js";
import {
  escalationUserIdsForTask,
  filterVisibleTasks,
  loadReceiverAccessContext,
} from "../lib/access.js";

const DIGEST_HOUR = parseInt(process.env.DAILY_DIGEST_HOUR || "18", 10);
const ESCALATION_MINUTES = parseInt(process.env.REMINDER_ESCALATION_MINUTES || "15", 10);

async function claimReminder(db, { id, fromStatus, toStatus }) {
  const claimedAt = new Date();
  const result = await db.reminder.updateMany({
    where: { id, status: fromStatus },
    data: { status: toStatus, processingStartedAt: claimedAt },
  });
  return result.count === 1 ? claimedAt : null;
}

function deliveryFailed(delivery) {
  if (delivery.delivered || delivery.simulated) return false;
  return !["notifications_disabled_by_user", "access_removed"].includes(delivery.reason);
}

function deliveryStatus(deliveries, success) {
  if (deliveries.some(result => result.delivered || result.simulated)) return success;
  return deliveries.some(deliveryFailed) ? "FAILED" : "CANCELLED";
}

function deliverySummary(deliveries) {
  const channels = new Set();
  let deliveredCount = 0;
  let simulatedCount = 0;
  let blockedCount = 0;
  let failedCount = 0;

  for (const delivery of deliveries) {
    if (delivery.channel) channels.add(delivery.channel);
    if (delivery.delivered) deliveredCount += 1;
    if (delivery.simulated) simulatedCount += 1;
    if (["notifications_disabled_by_user", "access_removed"].includes(delivery.reason)) blockedCount += 1;
    if (deliveryFailed(delivery)) failedCount += 1;
  }

  return {
    recipientCount: deliveries.length,
    deliveredCount,
    simulatedCount,
    blockedCount,
    failedCount,
    deliveryChannels: [...channels].sort(),
  };
}

function userLocalParts(date, timezone) {
  const fmt = new Intl.DateTimeFormat("en-CA", {
    timeZone: timezone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  });
  const parts = Object.fromEntries(fmt.formatToParts(date).filter((part) => part.type !== "literal").map((part) => [part.type, part.value]));
  return {
    date: `${parts.year}-${parts.month}-${parts.day}`,
    hour: Number(parts.hour),
    minute: Number(parts.minute),
  };
}

// A crashed worker may have handed the message to a provider. Never
// automatically replay an ambiguous delivery without provider deduplication.
export function failStaleReminders(db) {
  return db.reminder.updateMany({
    where: {
      status: { in: ["PROCESSING", "ESCALATING"] },
      processingStartedAt: { lte: new Date(Date.now() - 15 * 60_000) },
    },
    data: { status: "FAILED", processingStartedAt: null },
  });
}

export async function processPendingReminders(db) {
  const reminders = await db.reminder.findMany({
    where: {
      status: { in: ["PENDING", "SNOOZED"] },
      scheduledAt: { lte: new Date() },
      task: { status: { notIn: ["DONE", "SKIPPED"] } },
    },
    include: {
      task: {
        include: {
          circle: true,
        },
      },
    },
  });

  for (const reminder of reminders) {
    const claimedAt = await claimReminder(db, {
      id: reminder.id,
      fromStatus: reminder.status,
      toStatus: "PROCESSING",
    });
    if (!claimedAt) continue;

    const targetUserId = reminder.task.assigneeId || reminder.task.creatorId;
    let reminderType = "reminder";
    if (reminder.task.assigneeId) {
      const member = await db.circleMember.findUnique({
        where: { userId_circleId: { userId: reminder.task.assigneeId, circleId: reminder.task.circleId } },
        select: { role: true },
      });
      if (member?.role === "RECIPIENT") reminderType = "recipientReminder";
    }
    const deliveries = await sendReminderNotifications({
      db,
      task: reminder.task,
      type: reminderType,
      userIds: [targetUserId],
    });
    const status = deliveryStatus(deliveries, "SENT");
    const sentAt = status === "SENT" ? new Date() : null;
    await db.reminder.update({
      where: { id: reminder.id, status: "PROCESSING", processingStartedAt: claimedAt },
      data: {
        status,
        sentAt,
        processingStartedAt: null,
        snoozedUntil: null,
        escalationDueAt: !sentAt ? null : new Date(sentAt.getTime() + ESCALATION_MINUTES * 60 * 1000),
      },
    });
    if (!sentAt) continue;
    await logEvent(db, {
      type: "REMINDER_SENT",
      circleId: reminder.task.circleId,
      actorId: null,
      payload: {
        taskId: reminder.taskId,
        recipientId: reminder.task.recipientId ?? null,
        status,
        sentAt,
        ...deliverySummary(deliveries),
      },
    });
  }
}

export async function processEscalations(db) {
  const now = new Date();
  const reminders = await db.reminder.findMany({
    where: {
      status: "SENT",
      escalationDueAt: { lte: now },
      task: { status: { notIn: ["DONE", "SKIPPED"] } },
    },
    include: {
      task: {
        include: {
          circle: {
            include: {
              members: true,
            },
          },
        },
      },
    },
  });

  for (const reminder of reminders) {
    const claimedAt = await claimReminder(db, {
      id: reminder.id,
      fromStatus: "SENT",
      toStatus: "ESCALATING",
    });
    if (!claimedAt) continue;

    const activeRecipientAccesses = reminder.task.recipientId
      ? await db.careRecipientAccess.findMany({
        where: {
          recipientId: reminder.task.recipientId,
          revokedAt: null,
        },
      })
      : [];
    const userIds = escalationUserIdsForTask({
      task: reminder.task,
      circleMembers: reminder.task.circle.members,
      activeRecipientAccesses,
    });
    const deliveries = await sendReminderNotifications({
      db,
      task: reminder.task,
      type: "escalation",
      userIds,
    });
    const status = deliveryStatus(deliveries, "ESCALATED");
    const escalatedAt = status === "ESCALATED" ? new Date() : null;
    await db.reminder.update({
      where: { id: reminder.id, status: "ESCALATING", processingStartedAt: claimedAt },
      data: {
        status,
        escalatedAt,
        processingStartedAt: null,
      },
    });
    if (!escalatedAt) continue;
    await logEvent(db, {
      type: "REMINDER_ESCALATED",
      circleId: reminder.task.circleId,
      actorId: null,
      payload: {
        taskId: reminder.taskId,
        recipientId: reminder.task.recipientId ?? null,
        status,
        escalatedAt,
        ...deliverySummary(deliveries),
      },
    });
  }
}

export async function processDigests(db, at = new Date()) {
  const users = await db.user.findMany({
    where: {
      timezone: { not: null },
      memberships: { some: {} },
      notifDigest: true,
      deletionRequestedAt: null,
    },
    select: { id: true, timezone: true },
  });

  for (const user of users) {
    const timezone = user.timezone;
    if (!timezone) continue;
    const now = userLocalParts(at, timezone);
    if (now.hour !== DIGEST_HOUR) continue;

    const existing = await db.digestLog.findUnique({
      where: { userId_date: { userId: user.id, date: now.date } },
    });
    // A null lease is a completed digest, including all pre-migration rows.
    const staleBefore = new Date(Date.now() - 5 * 60_000);
    if (existing && (!existing.processingStartedAt || existing.processingStartedAt > staleBefore)) continue;

    const claimedAt = new Date();
    const id = existing?.id ?? randomUUID();
    const claim = existing
      ? await db.digestLog.updateMany({
          where: { id, processingStartedAt: existing.processingStartedAt },
          data: { processingStartedAt: claimedAt },
        })
      : await db.digestLog.createMany({
          data: [{ id, userId: user.id, date: now.date, processingStartedAt: claimedAt }],
          skipDuplicates: true,
        });
    if (claim.count !== 1) continue;
    // Rebuild the audience and counts after claiming, including on retries.
    // One snapshot prevents mixing old grants with newly created tasks.
    const snapshot = await db.$transaction(async db => {
      const current = await db.user.findUnique({
        where: { id: user.id },
        select: { email: true, notifDigest: true, deletionRequestedAt: true, timezone: true },
      });
      if (!current || current.timezone !== timezone || current.deletionRequestedAt || !current.notifDigest) return null;
      const memberships = await db.circleMember.findMany({
        where: { userId: user.id },
      });
      if (memberships.length === 0) return null;

      const dueToday = [];
      const overdue = [];
      const completedToday = [];

      for (const membership of memberships) {
        const accessContext = await loadReceiverAccessContext(db, {
          circleId: membership.circleId,
          member: membership,
          userId: user.id,
        });
        const circleTasks = await db.task.findMany({
          where: {
            circleId: membership.circleId,
            archivedAt: null,
          },
          select: {
            circleId: true, recipientId: true, creatorId: true, assigneeId: true,
            status: true, dueAt: true, updatedAt: true,
          },
        });
        const visibleTasks = filterVisibleTasks(circleTasks, {
          member: membership,
          userId: user.id,
          accessContext,
        });

        dueToday.push(
          ...visibleTasks.filter((task) => task.dueAt && !["DONE", "SKIPPED"].includes(task.status)),
        );
        overdue.push(
          ...visibleTasks.filter((task) => task.dueAt && task.dueAt < at && !["DONE", "SKIPPED"].includes(task.status)),
        );
        completedToday.push(
          ...visibleTasks.filter((task) => task.status === "DONE" && userLocalParts(task.updatedAt, timezone).date === now.date),
        );
      }

      return {current, memberships, dueToday, overdue, completedToday};
    }, { isolationLevel: "RepeatableRead" });
    if (!snapshot) continue;
    const {current, memberships, dueToday, overdue, completedToday} = snapshot;
    const digestResult = await sendDailyDigest({
      user: current,
      idempotencyKey: "digest/" + id,
      digestDate: now.date,
      dueToday,
      overdue,
      completedToday,
    });

    if (!digestResult.delivered && !digestResult.simulated) continue;

    const completed = await db.digestLog.updateMany({
      where: { id, processingStartedAt: claimedAt },
      data: { processingStartedAt: null, messageId: digestResult.messageId ?? null },
    });
    if (completed.count !== 1) continue;

    if (memberships[0]?.circleId) {
      await logEvent(db, {
        type: "DIGEST_SENT",
        circleId: memberships[0].circleId,
        actorId: null,
        payload: { date: now.date, simulated: Boolean(digestResult.simulated) },
      });
    }
  }
}

export async function processTaskArchiving(db) {
  const circles = await db.careCircle.findMany({
    select: { id: true, archiveAfterDays: true },
  });

  for (const circle of circles) {
    const archiveAfterDays = Math.max(1, circle.archiveAfterDays ?? 7);
    const cutoff = new Date(Date.now() - archiveAfterDays * 24 * 60 * 60 * 1000);
    await db.task.updateMany({
      where: {
        circleId: circle.id,
        archivedAt: null,
        completedAt: { lte: cutoff },
        status: { in: ["DONE", "SKIPPED"] },
      },
      data: { archivedAt: new Date() },
    });
  }
}

async function createRecurringOccurrence(tx, task, dueAt) {
  const createdTask = await tx.task.create({
    data: {
      title: task.title,
      recipientId: task.recipientId,
      notes: task.notes,
      dueAt,
      priority: task.priority,
      recurrenceFrequency: task.recurrenceFrequency,
      recurrenceInterval: task.recurrenceInterval,
      recurrenceWeekdays: task.recurrenceWeekdays ?? [],
      recurrenceEndsAt: task.recurrenceEndsAt ?? null,
      seriesId: task.seriesId,
      circleId: task.circleId,
      creatorId: task.creatorId,
      assigneeId: task.assigneeId ?? null,
    },
  });

  await tx.reminder.create({
    data: {
      taskId: createdTask.id,
      scheduledAt: new Date(dueAt.getTime() - 15 * 60 * 1000),
    },
  });

  return createdTask;
}

export async function processRecurringOccurrences(db) {
  const now = new Date();
  const recurringTasks = await db.task.findMany({
    where: {
      archivedAt: null,
      dueAt: { lte: now },
      recurrenceFrequency: { not: "NONE" },
    },
  });

  for (const seedTask of recurringTasks) {
    if (!isRecurringTask(seedTask) || !seedTask.seriesId) continue;

    await db.$transaction(async (tx) => {
      await lockRecurringSeries(tx, seedTask.seriesId);
      let currentTask = await tx.task.findFirst({
        where: { id: seedTask.id, seriesId: seedTask.seriesId, archivedAt: null, dueAt: { lte: now } },
      });
      if (!currentTask || !isRecurringTask(currentTask)) return;
      for (let index = 0; index < 180; index += 1) {
        const nextDueAt = nextDueAtForTask(currentTask);
        if (!nextDueAt) break;

        let nextTask = await tx.task.findFirst({
          where: {
            circleId: currentTask.circleId,
            seriesId: currentTask.seriesId,
            dueAt: nextDueAt,
          },
        });

        if (!nextTask) {
          nextTask = await createRecurringOccurrence(tx, currentTask, nextDueAt);
        }

        if (!nextTask?.dueAt || nextTask.dueAt > now) break;
        currentTask = nextTask;
      }
    });
  }
}

export async function purgeExpiredResetCodesJob(db, logger = console, now = new Date()) {
  const result = await purgeExpiredResetCodes(db, now);
  logger.info?.({ deleted: result.deleted }, "Expired reset codes purged");
  return result;
}

export function startScheduler(db, logger = console, maintenance = db) {
  if (process.env.DISABLE_SCHEDULER === "true") {
    logger.info?.("CareLoop scheduler disabled via DISABLE_SCHEDULER=true");
    return { stop() {} };
  }

  const jobs = [
    cron.schedule("*/5 * * * *", async () => {
      try { await recoverRevocations(maintenance); }
      catch { logger.error?.("Audit recovery failed"); }
    }),
    cron.schedule("17 3 * * *", async () => {
      try { await expireEvidence(maintenance); }
      catch { logger.error?.("Audit expiration failed"); }
    }),
    cron.schedule("* * * * *", async () => {
      try {
        await failStaleReminders(db);
        await processPendingReminders(db);
      } catch (error) {
        logger.error?.( "processPendingReminders failed");
      }
    }),
    cron.schedule("* * * * *", async () => {
      try {
        await processEscalations(db);
      } catch (error) {
        logger.error?.( "processEscalations failed");
      }
    }),
    cron.schedule("* * * * *", async () => {
      try {
        await processDigests(db);
      } catch (error) {
        logger.error?.( "processDigests failed");
      }
    }),
    cron.schedule("0 * * * *", async () => {
      try {
        await processTaskArchiving(db);
      } catch (error) {
        logger.error?.( "processTaskArchiving failed");
      }
    }),
    cron.schedule("0 * * * *", async () => {
      try {
        await processRecurringOccurrences(db);
      } catch (error) {
        logger.error?.( "processRecurringOccurrences failed");
      }
    }),
    cron.schedule("0 * * * *", async () => {
      try {
        await purgeExpiredResetCodesJob(maintenance, logger);
      } catch (error) {
        logger.error?.("purgeExpiredResetCodes failed");
      }
    }),
  ];

  logger.info?.("CareLoop scheduler started");
  return {
    stop() {
      jobs.forEach((job) => job.stop());
    },
  };
}
