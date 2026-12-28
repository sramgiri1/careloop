BEGIN;

-- Existing tasks have no planner command and may all retain NULL.
ALTER TABLE "Task" ADD COLUMN "plannerCommand" TEXT;
CREATE UNIQUE INDEX "Task_plannerCommand_key" ON "Task"("plannerCommand");

COMMIT;
