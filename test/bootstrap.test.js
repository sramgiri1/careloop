import test from "node:test";
import assert from "node:assert/strict";
import Fastify from "fastify";
import rateLimit from "@fastify/rate-limit";

test("production plugin set starts on Fastify 5", async () => {
  const app = Fastify({ logger: false });
  await app.register(rateLimit, { global: true, max: 2, timeWindow: "1 minute", ban: -1 });
  app.get("/health", async () => ({ status: "ok" }));
  await app.ready();
  const first = await app.inject({ method: "GET", url: "/health" });
  assert.equal(first.statusCode, 200);
  await app.inject({ method: "GET", url: "/health" });
  const limited = await app.inject({ method: "GET", url: "/health" });
  assert.equal(limited.statusCode, 429);
  assert.match(limited.headers["retry-after"] ?? "", /^[1-9]/);
  await app.close();
});

test("ban -1 keeps a 429 instead of switching to 403", async () => {
  const app = Fastify({ logger: false });
  await app.register(rateLimit, { global: true, max: 1, timeWindow: "1 minute", ban: -1 });
  app.get("/health", async () => ({ status: "ok" }));
  await app.ready();
  await app.inject({ method: "GET", url: "/health" });
  const again = await app.inject({ method: "GET", url: "/health" });
  assert.equal(again.statusCode, 429);
  await app.close();
});
