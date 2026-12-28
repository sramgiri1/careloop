ALTER TABLE "User" ADD COLUMN "emailVerifiedAt" TIMESTAMP(3);
ALTER TABLE "PasswordResetCode" ADD COLUMN "emailDispatchedAt" TIMESTAMP(3);
