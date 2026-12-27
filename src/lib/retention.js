// Removes password reset codes that are expired or already consumed.
// Does not touch active, unexpired codes. Safe to run repeatedly.

export async function purgeExpiredResetCodes(db, now = new Date()) {
  const result = await db.passwordResetCode.deleteMany({
    where: {
      OR: [
        { expiresAt: { lt: now } },
        { consumedAt: { not: null } },
      ],
    },
  });
  return { deleted: result.count ?? 0 };
}
