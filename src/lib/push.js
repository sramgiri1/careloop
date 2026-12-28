import { alias, record } from "./audit.js";
import { canViewTask } from "./access.js";
import crypto from "crypto";
import http2 from "node:http2";
import { Resend } from "resend";

const APNS_KEY_ID = process.env.APNS_KEY_ID || "";
const APNS_TEAM_ID = process.env.APNS_TEAM_ID || "";
const APNS_KEY = process.env.APNS_KEY || "";
const APNS_TOPIC = process.env.APNS_TOPIC || "com.careloop.ios";
const APNS_HOST = process.env.APNS_HOST || "api.sandbox.push.apple.com";
const RESEND_FROM = process.env.RESEND_FROM || "CareLoop <noreply@careloop.local>";

let cachedApnsToken = null;
let cachedApnsIssuedAt = 0;

function base64url(value) {
  return Buffer.from(value)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

function hasApnsConfig() {
  return Boolean(APNS_KEY_ID && APNS_TEAM_ID && APNS_KEY);
}

function createApnsJwt() {
  const now = Math.floor(Date.now() / 1000);
  if (cachedApnsToken && now - cachedApnsIssuedAt < 3000) return cachedApnsToken;

  const header = base64url(JSON.stringify({ alg: "ES256", kid: APNS_KEY_ID }));
  const claims = base64url(JSON.stringify({ iss: APNS_TEAM_ID, iat: now }));
  const unsigned = `${header}.${claims}`;
  const signer = crypto.createSign("sha256");
  signer.update(unsigned);
  signer.end();
  const signature = signer.sign({ key: APNS_KEY, dsaEncoding: "ieee-p1363" });
  cachedApnsIssuedAt = now;
  cachedApnsToken = `${unsigned}.${base64url(signature)}`;
  return cachedApnsToken;
}

function taskNotificationContent(type, taskTitle, extra) {
  switch (type) {
    case "assignment":
      return {
        title: "New CareLoop task",
        body: `You were assigned: ${taskTitle}`,
      };
    case "recipientAssignment":
      return {
        title: "A care reminder was set for you",
        body: taskTitle,
      };
    case "recipientReminder":
      return {
        title: "Care reminder",
        body: taskTitle,
      };
    case "escalation":
      return {
        title: "Task still needs attention",
        body: `${taskTitle} is still not done.`,
      };
    case "taskCompletedForRecipient":
      return {
        title: "Care task completed",
        body: `${extra ?? "Your caregiver"} completed: ${taskTitle}`,
      };
    case "recipientCompletedTask":
      return {
        title: `${extra ?? "Care receiver"} completed a task`,
        body: taskTitle,
      };
    default:
      return {
        title: "Task reminder",
        body: `${taskTitle} is due soon.`,
      };
  }
}

async function sendApns({ pushToken, payload }) {
  if (!hasApnsConfig()) {
    return { delivered: false, simulated: true, channel: "PUSH", reason: "apns_not_configured", payload };
  }

  return new Promise((resolve) => {
    let client;
    const finish = (result) => {
      clearTimeout(timer);
      client?.destroy();
      resolve({ channel: "PUSH", ...result });
    };
    const failed = () => finish({ delivered: false, reason: "apns_request_failed" });
    const timer = setTimeout(failed, 10000);
    try {
      const token = createApnsJwt();
      client = http2.connect("https://" + APNS_HOST);
      client.on("error", failed);
      const stream = client.request({
        ":method": "POST",
        ":path": "/3/device/" + encodeURIComponent(pushToken),
        authorization: "bearer " + token,
        "apns-topic": APNS_TOPIC,
        "apns-push-type": "alert",
        "content-type": "application/json"
      });
      let statusCode, responseBody = "";
      stream.on("error", failed);
      stream.on("response", headers => { statusCode = headers[":status"]; });
      stream.setEncoding("utf8");
      stream.on("data", chunk => { responseBody += chunk; });
      stream.on("end", () => finish({
        delivered: statusCode === 200, statusCode, responseBody,
        ...(statusCode === 200 ? {} : { reason: "apns_request_failed" })
      }));
      stream.end(JSON.stringify(payload));
    } catch { failed(); }
  });
}

async function sendEmail({ to, subject, html, idempotencyKey }) {
  const apiKey = process.env.RESEND_API_KEY || "";
  if (!apiKey) {
    return { delivered: true, simulated: true, channel: "EMAIL", messageId: null, reason: "resend_not_configured" };
  }

  const resend = new Resend(apiKey);
  const result = await resend.emails.send({
    from: RESEND_FROM,
    to,
    subject,
    html,
  }, { idempotencyKey });
  if (result.error || !result.data?.id) {
    return { delivered:false, channel:"EMAIL", reason:"provider_rejected" };
  }
  return { delivered:true, channel:"EMAIL", messageId:result.data.id };
}

export function taskPushPayload(user, userId, task, type, extra) {
  const content = taskNotificationContent(type, task.title, extra);
  const detailed = user.notificationPreview === "detailed";
  const balanced = user.notificationPreview === "balanced";
  const completed = type === "taskCompletedForRecipient" || type === "recipientCompletedTask";
  const taskAlert = !completed && task.assigneeId === userId && detailed;
  const circle = task.circleId ?? task.circle?.id;
  return {
    aps: {
      alert: detailed ? { title: content.title, body: content.body } : {
        title: balanced ? (completed ? "Task completed" : "Care reminder") : "CareLoop",
        body: "Open CareLoop to review an update."
      },
      sound: "default",
      category: taskAlert ? (task.dueAt ? "CARE_DUE" : "CARE_TASK") : "CARE_VIEW",
      "thread-id": circle || "careloop"
    },
    userId,
    issuedAt: Date.now(),
    taskId: task.id,
    circleId: task.circleId ?? task.circle?.id ?? null,
    recipientId: task.recipientId ?? task.recipient?.id ?? null,
    type,
  };
}

async function visibleAtDispatch(db, userId, task) {
  const member = await db.circleMember.findUnique({
    where:{userId_circleId:{userId,circleId:task.circleId}},
  });
  if (!member) return false;
  if (!task.recipientId) return member.role === "ADMIN" || task.assigneeId === userId;
  const receiver = await db.careRecipient.findFirst({
    where:{id:task.recipientId,circleId:task.circleId},
  });
  if (!receiver) return false;
  const [accessGrant] = member.role === "MEMBER" ? await db.careRecipientAccess.findMany({
    where:{memberId:member.id,recipientId:receiver.id,revokedAt:null},
  }) : [];
  return canViewTask({member,userId,task,receiver,accessGrant});
}

export async function deliverTaskNotification(args) {
  const {db, userId, task} = args;
  const user = await db.user.findUnique({ where: { id: userId } });
  if (!user || user.deletionRequestedAt) {
    return { delivered: false, channel: "NONE", reason: "user_not_found" };
  }
  const attempt = crypto.randomUUID();
  const scope = { circle:task.circleId, objectRef:alias("task",task.id) };
  const facts = { attempt, recipient:alias("user",userId) };
  if (!task.circleId || !await visibleAtDispatch(db,userId,task)) {
    if (db.auditEntry) await record(db,"notification.suppressed","delivery",facts,{...scope,outcome:"denied"});
    return { delivered:false, channel:"NONE", reason:"access_removed" };
  }
  if (db.auditEntry) await record(db,"notification.attempt","delivery",facts,scope);
  const result = await dispatch(args, user);
  const outcome = result.simulated ? "simulated" : result.delivered ? "provider_accepted" :
    result.channel === "NONE" ? "suppressed" : "failed";
  if (db.auditEntry) await record(db,"notification.result","delivery",{...facts,channel:result.channel},{...scope,outcome});
  return result;
}

async function dispatch({ userId, task, type, extra }, user) {
  // "recipientReminder" is a time-based care reminder sent to the recipient — treated as an
  // assignment-type notification so it respects the recipient's notifAssignments preference.
  const isAssignmentType = type === "assignment" || type === "recipientAssignment" ||
    type === "recipientReminder" || type === "taskCompletedForRecipient" || type === "recipientCompletedTask";
  const isEscalationType = type === "escalation";

  if (isAssignmentType && user.notifAssignments === false)
    return { delivered: false, channel: "NONE", reason: "notifications_disabled_by_user" };
  if (isEscalationType && user.notifEscalations === false)
    return { delivered: false, channel: "NONE", reason: "notifications_disabled_by_user" };

  const payload = taskPushPayload(user, userId, task, type, extra);

  if (user.pushToken) {
    const pushResult = await sendApns({ pushToken: user.pushToken, payload });
    if (pushResult.delivered || pushResult.simulated) return pushResult;
  }

  if (!user.email) {
    return { delivered: false, channel: "NONE", reason: "no_push_token_or_email" };
  }

  try {
    return await sendEmail({
      to: user.email,
      // A detailed lock-screen preference is not permission to send
      // names or task contents through a separate email provider.
      subject: "CareLoop update",
      html: "<p>There is an update in your care circle. Open CareLoop to review it.</p>",
    });
  } catch {
    return { delivered: false, channel: "EMAIL", reason: "provider_unavailable" };
  }
}

export async function sendReminderNotifications({ db, task, type, userIds }) {
  const deliveries = [];
  for (const userId of userIds) {
    deliveries.push(await deliverTaskNotification({ db, userId, task, type }));
  }
  return deliveries;
}

export async function sendDailyDigest({ user, idempotencyKey, dueToday, overdue, completedToday }) {
  if (user.deletionRequestedAt || user.notifDigest === false) {
    return { delivered: false, channel: "NONE", reason: "notifications_disabled_by_user" };
  }

  if (!user.email) {
    return { delivered: false, channel: "NONE", reason: "user_has_no_email" };
  }

  try {
    return await sendEmail({
      to: user.email,
      subject: "CareLoop daily digest",
      idempotencyKey,
      html: "<p>Open CareLoop for your latest plan.</p>" +
        "<p>Upcoming or overdue tasks · " + dueToday.length +
        "<br>Overdue · " + overdue.length + "<br>Completed today · " + completedToday.length + "</p>",
    });
  } catch {
    return { delivered: false, channel: "EMAIL", reason: "provider_unavailable" };
  }
}
