// Restricted operator command. No network-facing admin endpoint.
import { PrismaClient } from "@prisma/client";
import { resolveTarget } from "../src/lib/deletion.js";
const db = new PrismaClient();
try {
  const [receipt, target] = process.argv.slice(2);
  if (!receipt || !target) throw new Error("Receipt and target required");
  const result = await resolveTarget(db, receipt, target, process.env.PRIVACY_OPERATOR_ID,
    process.env.PRIVACY_EVIDENCE_REF, Number(process.env.APPROVED_CASE_RETENTION_DAYS));
  console.log(JSON.stringify(result));
} catch (e) {
  console.error(e.name === "Error" ? e.message : "Deletion target could not be verified. Case remains pending.");
  process.exitCode = 1;
} finally { await db.$disconnect(); }
