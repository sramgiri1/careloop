BEGIN;
LOCK TABLE "User" IN SHARE ROW EXCLUSIVE MODE;

-- APNs tokens are hex. Preserve opaque tokens from other clients.
UPDATE "User" SET "pushToken" = lower("pushToken")
WHERE "pushToken" ~ '^[0-9A-Fa-f]+$' AND "pushToken" <> lower("pushToken");

-- An ambiguous registration must be reclaimed by a signed-in device.
UPDATE "User" SET "pushToken" = NULL, "notificationPreview" = 'private'
WHERE "pushToken" IN (
  SELECT "pushToken" FROM "User" WHERE "pushToken" IS NOT NULL
  GROUP BY "pushToken" HAVING count(*) > 1
);
CREATE UNIQUE INDEX "User_pushToken_key" ON "User"("pushToken");
COMMIT;
