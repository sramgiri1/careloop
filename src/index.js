import "dotenv/config";
import Fastify, { LogController } from "fastify";
import cors            from "@fastify/cors";
import formbody        from "@fastify/formbody";
import rateLimit       from "@fastify/rate-limit";
import { PrismaClient } from "@prisma/client";

import { auditedClient, installAudit } from "./lib/audit.js";
import privacy from "./routes/privacy.js";
import authPlugin from "./plugins/auth.js";
import authRoutes from "./routes/auth.js";
import health     from "./routes/health.js";
import circles    from "./routes/circles.js";
import appointments from "./routes/appointments.js";
import handoffs from "./routes/handoffs.js";
import tasks      from "./routes/tasks.js";
import users      from "./routes/users.js";
import { startScheduler } from "./scheduler/index.js";
import { assertProductionEnvironment } from "./lib/env.js";

const app = Fastify({
  // Trust one reverse-proxy hop so req.ip is the client, not the proxy.
  trustProxy: 1,
  logController: new LogController({ disableRequestLogging: true }),
  logger: { serializers: {
    req: req => ({ method: req.method }),
    err: () => ({ message: "Request failed" }),
  } },
});
const environmentReport = assertProductionEnvironment();
if (process.env.NODE_ENV === "production") {
  for (const warning of environmentReport.warnings) {
    app.log.warn({ warning }, "CareLoop production environment warning");
  }
}

const raw = new PrismaClient();
const db = auditedClient(raw);
installAudit(app, raw);
app.setErrorHandler((error, req, reply) => {
  const code = error.statusCode;
  if (Number.isInteger(code) && code >= 400 && code < 500) {
    return reply.code(code).send({ error: "Request could not be completed" });
  }
  req.log.error("API operation failed");
  return reply.code(500).send({ error: "Operation unavailable" });
});

app.decorate("db", db);

await app.register(cors);
await app.register(formbody);
await app.register(rateLimit, {
  global: true,
  max: 1000,
  timeWindow: "1 minute",
  ban: -1, // keep returning 429; 0 would switch to 403
});
await app.register(authPlugin);

app.register(health);
app.register(authRoutes);
app.register(users);
app.register(privacy);
app.register(circles);
app.register(tasks);
app.register(appointments);
app.register(handoffs);

export { app };
if (process.env.CARELOOP_SKIP_LISTEN !== "1") {
  const port = parseInt(process.env.PORT || "3000");
  await app.listen({ port, host: "0.0.0.0" });
  startScheduler(db, app.log);
  console.log(`CareLoop API running on port ${port}`);
}

let shuttingDown = false;
async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  app.log.info({ signal }, "Shutting down CareLoop API");
  try {
    await app.close();
    await raw.$disconnect();
    process.exit(0);
  } catch (error) {
    app.log.error({ error }, "CareLoop API shutdown failed");
    process.exit(1);
  }
}

process.once("SIGINT", shutdown);
process.once("SIGTERM", shutdown);
