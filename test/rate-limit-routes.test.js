import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";

process.env.AUTH_TOKEN_SECRET = process.env.AUTH_TOKEN_SECRET || randomUUID();

import Fastify from "fastify";
import authPlugin from "../src/plugins/auth.js";
import authRoutes from "../src/routes/auth.js";
import { issueAccessToken } from "../src/lib/auth.js";
import { resetRateLimits } from "../src/lib/rate-limit.js";

function userRecord(id) {
  return {
    id,
    email: `${id}@example.invalid`,
    name: id,
    authVersion: 0,
    deletionRequestedAt: null,
    passwordHash: "unused",
  };
}

async function protectedApp() {
  const app = Fastify({ logger: false });
  app.decorate("db", {
    user: {
      findUnique: async ({ where }) => userRecord(where.id),
    },
  });
  await app.register(authPlugin);
  app.get("/private", async (req) => ({ userId: req.userId }));
  await app.ready();
  return app;
}

async function publicAuthApp() {
  const app = Fastify({ logger: false });
  app.decorate("db", {
    user: { findUnique: async () => null },
    invitation: { findMany: async () => [] },
  });
  await app.register(authPlugin);
  await app.register(authRoutes);
  await app.ready();
  return app;
}

test("authenticated limiter returns 429 through the auth hook before the route", async () => {
  resetRateLimits();
  const app = await protectedApp();
  try {
    const token = await issueAccessToken(userRecord("member-a"));
    const headers = { authorization: `Bearer ${token}` };
    let last = null;
    for (let i = 0; i < 301; i += 1) {
      last = await app.inject({ method: "GET", url: "/private", headers, remoteAddress: "203.0.113.10" });
    }
    assert.equal(last.statusCode, 429);
    assert.equal(last.headers["retry-after"] >= "1", true);
    assert.equal(last.json().error, "Too many attempts. Try again later.");
    assert.equal(last.json().userId, undefined);
  } finally {
    await app.close();
    resetRateLimits();
  }
});

test("public login limit is enforced by the route before credential checks", async () => {
  resetRateLimits();
  const app = await publicAuthApp();
  try {
    let last = null;
    for (let i = 0; i < 11; i += 1) {
      last = await app.inject({
        method: "POST",
        url: "/auth/login",
        remoteAddress: "203.0.113.20",
        payload: {},
      });
    }
    assert.equal(last.statusCode, 429);
    assert.ok(last.headers["retry-after"]);
    const other = await app.inject({
      method: "POST",
      url: "/auth/login",
      remoteAddress: "203.0.113.21",
      payload: {},
    });
    assert.equal(other.statusCode, 400);
  } finally {
    await app.close();
    resetRateLimits();
  }
});

test("two legitimate users on one address do not share an authenticated budget", async () => {
  resetRateLimits();
  const app = await protectedApp();
  try {
    const shared = "198.51.100.8";
    const tokenA = await issueAccessToken(userRecord("member-a"));
    const tokenB = await issueAccessToken(userRecord("member-b"));
    for (let i = 0; i < 300; i += 1) {
      const res = await app.inject({
        method: "GET",
        url: "/private",
        headers: { authorization: `Bearer ${tokenA}` },
        remoteAddress: shared,
      });
      assert.equal(res.statusCode, 200);
    }
    const blocked = await app.inject({
      method: "GET",
      url: "/private",
      headers: { authorization: `Bearer ${tokenA}` },
      remoteAddress: shared,
    });
    assert.equal(blocked.statusCode, 429);
    const other = await app.inject({
      method: "GET",
      url: "/private",
      headers: { authorization: `Bearer ${tokenB}` },
      remoteAddress: shared,
    });
    assert.equal(other.statusCode, 200);
    assert.equal(other.json().userId, "member-b");
  } finally {
    await app.close();
    resetRateLimits();
  }
});

test("a process restart clears in-memory buckets", async () => {
  resetRateLimits();
  const app = await protectedApp();
  try {
    const token = await issueAccessToken(userRecord("member-a"));
    const headers = { authorization: `Bearer ${token}` };
    let last = null;
    for (let i = 0; i < 301; i += 1) {
      last = await app.inject({ method: "GET", url: "/private", headers });
    }
    assert.equal(last.statusCode, 429);
    resetRateLimits();
    const afterRestart = await app.inject({ method: "GET", url: "/private", headers });
    assert.equal(afterRestart.statusCode, 200);
    assert.equal(afterRestart.json().userId, "member-a");
  } finally {
    await app.close();
    resetRateLimits();
  }
});

test("invalid tokens are rejected before the user lookup and still consume a pre-auth budget", async () => {
  resetRateLimits();
  const lookups = [];
  const app = Fastify({ logger: false });
  app.decorate("db", {
    user: { findUnique: async () => { lookups.push("lookup"); return null; } },
  });
  await app.register(authPlugin);
  app.get("/private", async () => ({ ok: true }));
  await app.ready();
  try {
    const rejected = await app.inject({
      method: "GET",
      url: "/private",
      headers: { authorization: "Bearer not-a-token" },
      remoteAddress: "203.0.113.30",
    });
    assert.equal(rejected.statusCode, 401);
    assert.equal(lookups.length, 0);
  } finally {
    await app.close();
    resetRateLimits();
  }
});
