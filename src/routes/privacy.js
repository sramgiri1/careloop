import { ACTIVE_TERMS_VERSION, saveAcceptance, termsAcceptanceFromPayload } from "../lib/legal.js";
import { requestDeletion } from "../lib/deletion.js";

function recent(req) {
  const age = Math.floor(Date.now() / 1000) - req.auth?.issuedAt;
  return Number.isSafeInteger(age) && age >= 0 && age <= 300;
}

export default async function privacy(app) {
  const db = app.db;
  app.get("/privacy/agreements", async req => db.agreementReceipt.findMany({
    where: { userId: req.userId }, orderBy: { acceptedAt: "desc" },
    select: { version: true, digest: true, locale: true, acceptedAt: true, method: true },
  }));

  app.post("/privacy/agreements", async (req, reply) => {
    const data = termsAcceptanceFromPayload(req.body);
    if (!data) return reply.code(400).send({ error: "Review the current terms before accepting." });
    const userId = req.userId;
    return db.$transaction(async tx => {
      const prior = await tx.agreementReceipt.findUnique({
        where: { userId_version: { userId, version: ACTIVE_TERMS_VERSION } },
      });
      if (prior) return { acceptedAt: prior.acceptedAt };
      const user = await tx.user.update({ where: { id: userId }, data });
      const receipt = await saveAcceptance(tx, user, "REVIEW");
      return { acceptedAt: receipt.acceptedAt };
    });
  });

  // Export only the authenticated person's own entries, never another member's
  // profile, invitation, comment, audit entry, password hash or device token.
  app.post("/privacy/export", async (req, reply) => {
    if (!recent(req)) return reply.code(403).send({ error: "Sign in again and retry within five minutes." });
    const id = req.userId;
    return db.$transaction(async tx => {
      const account = await tx.user.findUniqueOrThrow({ where: { id }, select: {
        name: true, email: true, phone: true, createdAt: true, timezone: true,
        notifAssignments: true, notifEscalations: true, notifDigest: true, notificationPreview: true,
        receipts: { select: { version: true, digest: true, acceptedAt: true, method: true } },
      } });
      const memberships = await tx.circleMember.findMany({
        where: { userId: id }, select: { role: true, joinedAt: true },
      });
      return { exportedAt: new Date(), account, memberships };
    }, { isolationLevel: "RepeatableRead" });
  });

  app.post("/privacy/delete-account", async (req, reply) => {
    if (!recent(req)) return reply.code(403).send({ error: "Sign in again and retry within five minutes." });
    if (req.body?.confirmation !== "DELETE" || req.body?.accountId !== req.userId) {
      return reply.code(400).send({ error: "Confirm deletion of your own account." });
    }
    const result = await requestDeletion(db, req.userId, req.auth.tokenVersion);
    return reply.code(202).send(result);
  });
}
