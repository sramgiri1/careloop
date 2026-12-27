// In-memory limiter for public auth endpoints. Resets on process restart.
// Keys are route + client address so one noisy client cannot lock others out.

const buckets = new Map();

function keyFor(route, address) {
  return `${route}:${address || "unknown"}`;
}

function prune(now) {
  for (const [key, bucket] of buckets) {
    if (bucket.resetAt <= now) buckets.delete(key);
  }
}

export function rateLimit({ windowMs, max }) {
  return function check(route, address, now = Date.now()) {
    prune(now);
    const key = keyFor(route, address);
    const existing = buckets.get(key);
    if (!existing || existing.resetAt <= now) {
      buckets.set(key, { count: 1, resetAt: now + windowMs });
      return { limited: false, remaining: max - 1 };
    }
    existing.count += 1;
    if (existing.count > max) {
      return { limited: true, retryAfterMs: existing.resetAt - now };
    }
    return { limited: false, remaining: max - existing.count };
  };
}

export function resetRateLimits() {
  buckets.clear();
}

export const authAttemptLimit = rateLimit({ windowMs: 15 * 60 * 1000, max: 10 });
export const authCodeLimit = rateLimit({ windowMs: 15 * 60 * 1000, max: 5 });
