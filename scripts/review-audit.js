import { PrismaClient } from "@prisma/client";
import { review } from "../src/lib/audit-review.js";

const db = new PrismaClient();
try {
  if (!process.stdout.isTTY) throw new Error("Interactive terminal required");
  const [purpose, requestId] = process.argv.slice(2);
  const result = await review(db, purpose, process.env.PRIVACY_EVIDENCE_REF, requestId);
  console.log(JSON.stringify(result, null, 2));
} catch {
  console.error("Unable to complete restricted review. Check credentials, terminal, case reference and scope.");
  process.exitCode = 1;
} finally { await db.$disconnect(); }
