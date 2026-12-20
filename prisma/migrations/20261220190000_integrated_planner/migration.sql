BEGIN;

-- A scheduled appointment is separate from the activity log ("Event").
CREATE TABLE "CareEvent" (
    "id" TEXT NOT NULL,
    "recipientId" TEXT NOT NULL,
    "creatorMemberId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "startsAt" TIMESTAMP(3) NOT NULL,
    "timeZone" TEXT NOT NULL,
    "version" INTEGER NOT NULL DEFAULT 1,
    "needs" TEXT[] DEFAULT ARRAY[]::TEXT[],

    CONSTRAINT "CareEvent_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "CareEventTask" (
    "eventId" TEXT NOT NULL,
    "taskId" TEXT NOT NULL,

    CONSTRAINT "CareEventTask_pkey" PRIMARY KEY ("eventId", "taskId")
);

CREATE TABLE "CareEventViewer" (
    "eventId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "grantStamp" TEXT NOT NULL,

    CONSTRAINT "CareEventViewer_pkey" PRIMARY KEY ("eventId", "memberId")
);

-- Each occurrence owns a single handoff record, independent of its appointment.
CREATE TABLE "TaskHandoff" (
    "taskId" TEXT NOT NULL,
    "revision" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "recipientId" TEXT NOT NULL,
    "uncovered" BOOLEAN NOT NULL DEFAULT false,
    "pendingID" TEXT,
    "offeredBy" TEXT,
    "helperId" TEXT,
    "expiresAt" TIMESTAMP(3),
    "offerStamp" TEXT,
    "acceptedFor" TEXT,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "TaskHandoff_pkey" PRIMARY KEY ("taskId")
);

CREATE INDEX "CareEvent_recipientId_startsAt_idx" ON "CareEvent"("recipientId", "startsAt");
CREATE INDEX "CareEvent_creatorMemberId_idx" ON "CareEvent"("creatorMemberId");
CREATE INDEX "CareEventTask_taskId_idx" ON "CareEventTask"("taskId");
CREATE INDEX "CareEventViewer_memberId_idx" ON "CareEventViewer"("memberId");
CREATE INDEX "TaskHandoff_helperId_expiresAt_idx" ON "TaskHandoff"("helperId", "expiresAt");
CREATE INDEX "TaskHandoff_acceptedFor_idx" ON "TaskHandoff"("acceptedFor");
CREATE INDEX "TaskHandoff_uncovered_idx" ON "TaskHandoff"("uncovered");

ALTER TABLE "CareEvent" ADD CONSTRAINT "CareEvent_recipientId_fkey"
    FOREIGN KEY ("recipientId") REFERENCES "CareRecipient"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CareEvent" ADD CONSTRAINT "CareEvent_creatorMemberId_fkey"
    FOREIGN KEY ("creatorMemberId") REFERENCES "CircleMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CareEventTask" ADD CONSTRAINT "CareEventTask_eventId_fkey"
    FOREIGN KEY ("eventId") REFERENCES "CareEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CareEventTask" ADD CONSTRAINT "CareEventTask_taskId_fkey"
    FOREIGN KEY ("taskId") REFERENCES "Task"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CareEventViewer" ADD CONSTRAINT "CareEventViewer_eventId_fkey"
    FOREIGN KEY ("eventId") REFERENCES "CareEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CareEventViewer" ADD CONSTRAINT "CareEventViewer_memberId_fkey"
    FOREIGN KEY ("memberId") REFERENCES "CircleMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TaskHandoff" ADD CONSTRAINT "TaskHandoff_taskId_fkey"
    FOREIGN KEY ("taskId") REFERENCES "Task"("id") ON DELETE CASCADE ON UPDATE CASCADE;

COMMIT;
