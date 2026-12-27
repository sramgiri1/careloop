import test from "node:test";
import assert from "node:assert/strict";
import { authAttemptLimit, authCodeLimit, resetRateLimits } from "../src/lib/rate-limit.js";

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
