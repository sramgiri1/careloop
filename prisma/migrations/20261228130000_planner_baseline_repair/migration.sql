-- The historical db-push baseline already has the table. Preserve its rows.
CREATE TABLE IF NOT EXISTS "PremiumUpgradeRequest" (
    "id" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    "circleId" TEXT NOT NULL,
    "recipientId" TEXT NOT NULL,
    "requesterUserId" TEXT NOT NULL,

    CONSTRAINT "PremiumUpgradeRequest_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "PremiumUpgradeRequest_circleId_fkey" FOREIGN KEY ("circleId") REFERENCES "CareCircle"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "PremiumUpgradeRequest_recipientId_fkey" FOREIGN KEY ("recipientId") REFERENCES "CareRecipient"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "PremiumUpgradeRequest_requesterUserId_fkey" FOREIGN KEY ("requesterUserId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE INDEX IF NOT EXISTS "Invitation_status_expiresAt_idx" ON "Invitation"("status", "expiresAt");
CREATE INDEX IF NOT EXISTS "PremiumUpgradeRequest_circleId_recipientId_createdAt_idx" ON "PremiumUpgradeRequest"("circleId", "recipientId", "createdAt");
CREATE UNIQUE INDEX IF NOT EXISTS "PremiumUpgradeRequest_recipientId_requesterUserId_key" ON "PremiumUpgradeRequest"("recipientId", "requesterUserId");
