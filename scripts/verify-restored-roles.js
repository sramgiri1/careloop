// Run only on the disposable restored CI copy. Never provision a deployment here.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { PrismaClient } from "@prisma/client";
import { auditedClient, expireEvidence, recoverRevocations } from "../src/lib/audit.js";
import { review } from "../src/lib/audit-review.js";
import { requestDeletion, resolveTarget } from "../src/lib/deletion.js";
import { purgeExpiredResetCodes } from "../src/lib/retention.js";

const url = new URL(process.env.DATABASE_URL);
assert.ok(process.env.GITHUB_ACTIONS === "true" && process.env.NODE_ENV === "test"
  && url.hostname === "localhost" && url.port === "5432" && url.username === "postgres"
  && url.pathname === "/planner_restore" && !url.search && !url.hash);
process.env.AUDIT_REFERENCE_KEY = randomUUID();
const logins = { app: randomUUID(), reviewer: randomUUID(), operator: randomUUID(), scheduler: randomUUID() };
execFileSync("psql", ["-X", "-v", "ON_ERROR_STOP=1", "-1", url.href, "-f", "-"], {
  env: { ...process.env, ...logins },
  input: String.raw`
\i docs/sql/app-role.sql
\getenv app app
\getenv reviewer reviewer
\getenv operator operator
\getenv scheduler scheduler
ALTER ROLE careloop_app LOGIN PASSWORD :'app';
ALTER ROLE careloop_reviewer LOGIN PASSWORD :'reviewer';
ALTER ROLE careloop_operator LOGIN PASSWORD :'operator';
ALTER ROLE careloop_scheduler LOGIN PASSWORD :'scheduler';
`,
});

function addressFor(role) {
  const address = new URL(url);
  address.username = "careloop_" + role;
  address.password = logins[role];
  return address.href;
}
function client(role) {
  return new PrismaClient({ datasourceUrl: addressFor(role) });
}
const api = client("app"), reviewer = client("reviewer"), operator = client("operator"), jobs = client("scheduler");
try {
  for (const [db, role] of [[api,"app"], [reviewer,"reviewer"], [operator,"operator"], [jobs,"scheduler"]]) {
    const [row] = await db.$queryRaw`SELECT current_user::text AS login, current_database() AS db`;
    assert.equal(row.login, "careloop_" + role);
    assert.equal(row.db, "planner_restore");
  }
  process.env.CARELOOP_SKIP_LISTEN = "1";
  process.env.DATABASE_URL = addressFor("app");
  process.env.MAINTENANCE_DATABASE_URL = addressFor("scheduler");
  const { app } = await import("../src/index.js");
  try {
    await app.ready();
    assert.equal((await app.inject({ method: "GET", url: "/health" })).statusCode, 200);
    const [login] = await app.db.$queryRaw`SELECT current_user::text AS role`;
    assert.equal(login.role, "careloop_app");
  } finally {
    await app.close();
    await app.db.$disconnect();
  }
  const db = auditedClient(api);
  const rolledBack = randomUUID();
  await assert.rejects(db.$transaction(async tx => {
    await tx.user.create({data:{id:rolledBack, email:rolledBack+"@example.invalid", name:"Rollback"}});
    throw new Error("Abort fixture transaction");
  }), /Abort fixture transaction/);
  assert.equal(await api.user.count({where:{id:rolledBack}}), 0);
  const user = await db.user.create({ data:{ email: randomUUID()+"@example.invalid", name:"CI fixture" } });
  await api.passwordResetCode.create({data:{userId:user.id, codeHash:randomUUID(), expiresAt:new Date(0)}});
  assert.ok((await purgeExpiredResetCodes(jobs)).deleted >= 1);
  assert.equal(await api.passwordResetCode.count({where:{userId:user.id}}), 0);
  const requestId = randomUUID();
  await api.auditRecovery.create({ select:{id:true}, data:{
    requestId, actorRef:randomUUID(), circleRef:randomUUID(), grantRef:randomUUID(),
    memberRef:randomUUID(), subjectRef:randomUUID(),
  } });
  await Promise.all([recoverRevocations(jobs), recoverRevocations(jobs)]);
  await recoverRevocations(jobs);
  const trace = await review(reviewer, "TRACE", "synthetic", requestId);
  assert.equal(trace.length, 1);
  assert.equal(trace[0].source, "recovery");
  const ticket = await requestDeletion(db, user.id, user.authVersion);
  const queue = () => review(reviewer, "DELETION_QUEUE", "synthetic");
  assert.ok((await queue()).some(row => row.id === ticket.receipt));
  const result = await resolveTarget(operator, ticket.receipt, "DATABASE", "ci", "synthetic");
  assert.equal(await api.user.count({where:{id:user.id}}), 0);
  assert.deepEqual(result.remaining, ["PROCESSORS","BACKUPS","RESPONSE"]);
  const expired = randomUUID();
  await api.auditEntry.create({ select:{id:true}, data:{
    id:expired, source:"api", requestId:randomUUID(), action:"test", category:"read",
    facts:{}, outcome:"success", expiresAt:new Date(0),
  } });
  assert.equal(await reviewer.auditEntry.count({where:{id:expired}}), 1);
  assert.ok((await expireEvidence(jobs)).entries >= 1);
  assert.equal(await reviewer.auditEntry.count({where:{id:expired}}), 0);
  assert.ok((await queue()).some(row => row.id === ticket.receipt));
  console.log("Restricted Prisma clients verified recovery, expiry, review and pending external erasure");
} finally {
  await Promise.all([api,reviewer,operator,jobs].map(db => db.$disconnect()));
}
