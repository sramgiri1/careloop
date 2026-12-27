import test from "node:test";
import assert from "node:assert/strict";
import {
  authAttemptLimit,
  authCodeLimit,
  authenticatedApiLimit,
  clientAddress,
  rateLimitBucketCount,
  rejectIfLimited,
  resetRateLimits,
} from "../src/lib/rate-limit.js";

test("login attempts are limited per address and reset after the window", () => {
  resetRateLimits();
  const now = 1_700_000_000_000;
  for (let i = 0; i < 10; i += 1) {
    assert.equal(authAttemptLimit("login", "203.0.113.10", now).limited, false);
  }
  const blocked = authAttemptLimit("login", "203.0.113.10", now);
  assert.equal(blocked.limited, true);
  assert.ok(blocked.retryAfterMs > 0);
  assert.equal(authAttemptLimit("login", "203.0.113.11", now).limited, false);
  assert.equal(authAttemptLimit("signup", "203.0.113.10", now).limited, false);
  const later = now + 15 * 60 * 1000;
  assert.equal(authAttemptLimit("login", "203.0.113.10", later).limited, false);
});

test("reset code attempts use the tighter limit", () => {
  resetRateLimits();
  const now = 1_700_000_000_000;
  for (let i = 0; i < 5; i += 1) {
    assert.equal(authCodeLimit("reset-verify", "198.51.100.7", now).limited, false);
  }
  assert.equal(authCodeLimit("reset-verify", "198.51.100.7", now).limited, true);
  assert.equal(authCodeLimit("reset-request", "198.51.100.7", now).limited, false);
});

test("synthetic users on distinct addresses are not collapsed into one budget", () => {
  resetRateLimits();
  const now = 1_700_000_000_000;
  for (let index = 1; index <= 50; index += 1) {
    const result = authAttemptLimit("signup", `203.0.113.${index}`, now);
    assert.equal(result.limited, false, `address ${index} should not be limited`);
  }
  assert.equal(authAttemptLimit("signup", "203.0.113.1", now).limited, false);
  for (let i = 0; i < 9; i += 1) authAttemptLimit("signup", "203.0.113.1", now);
  assert.equal(authAttemptLimit("signup", "203.0.113.1", now).limited, true);
  assert.equal(authAttemptLimit("signup", "203.0.113.2", now).limited, false);
});

test("authenticated API limit is per user and does not use the public auth budget", () => {
  resetRateLimits();
  const now = 1_700_000_000_000;
  for (let i = 0; i < 300; i += 1) {
    assert.equal(authenticatedApiLimit("api", "user-a", now).limited, false);
  }
  assert.equal(authenticatedApiLimit("api", "user-a", now).limited, true);
  assert.equal(authenticatedApiLimit("api", "user-b", now).limited, false);
  assert.equal(authAttemptLimit("login", "user-a", now).limited, false);
});

test("retry-after is at least one second and does not echo the client identity", () => {
  const headers = {};
  const reply = {
    code() { return this; },
    header(name, value) { headers[name] = value; return this; },
    send(body) { return body; },
  };
  const body = rejectIfLimited(reply, { limited: true, retryAfterMs: 1500 });
  assert.equal(headers["retry-after"], "2");
  assert.equal(body.error, "Too many attempts. Try again later.");
  assert.ok(!JSON.stringify(body).includes("203.0.113"));
});

test("expired buckets are pruned and the map stays bounded", () => {
  resetRateLimits();
  const now = 1_700_000_000_000;
  authAttemptLimit("login", "203.0.113.10", now);
  assert.equal(rateLimitBucketCount(), 1);
  authAttemptLimit("login", "203.0.113.11", now + 15 * 60 * 1000);
  assert.equal(rateLimitBucketCount(), 1);
});

test("client address prefers the trusted request ip", () => {
  assert.equal(clientAddress({ ip: "203.0.113.5", socket: { remoteAddress: "10.0.0.1" } }), "203.0.113.5");
  assert.equal(clientAddress({ socket: { remoteAddress: "10.0.0.1" } }), "10.0.0.1");
  assert.equal(clientAddress({}), "unknown");
});
