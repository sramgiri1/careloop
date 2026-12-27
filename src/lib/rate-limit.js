import crypto from "node:crypto";
// In-process limiter for public auth and authenticated API routes.
// Deployment assumptions are recorded in docs/AGENT_A_SECURITY_TRIAGE.md.
// This is not a distributed limiter. Each process keeps its own buckets.

const buckets = new Map();
const MAX_BUCKETS = 10000;

function clamp(value, min, max, fallback) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, parsed));
}

function keyFor(route, identity) {
  return `${route}:${identity || "unknown"}`;
}

function prune(now) {
  for (const [key, bucket] of buckets) {
    if (bucket.resetAt <= now) buckets.delete(key);
  }
  if (buckets.size <= MAX_BUCKETS) return;
  const overflow = buckets.size - MAX_BUCKETS;
  let dropped = 0;
  for (const key of buckets.keys()) {
    buckets.delete(key);
    dropped += 1;
    if (dropped >= overflow) break;
  }
}

export function rateLimit({ windowMs, max }) {
  return function check(route, identity, now = Date.now()) {
    prune(now);
    const key = keyFor(route, identity);
    const existing = buckets.get(key);
    if (!existing || existing.resetAt <= now) {
      buckets.set(key, { count: 1, resetAt: now + windowMs });
      return { limited: false, remaining: max - 1, retryAfterMs: windowMs };
    }
    existing.count += 1;
    const retryAfterMs = Math.max(0, existing.resetAt - now);
    if (existing.count > max) {
      return { limited: true, remaining: 0, retryAfterMs };
    }
    return { limited: false, remaining: max - existing.count, retryAfterMs };
  };
}

export function resetRateLimits() {
  buckets.clear();
}

export function rateLimitBucketCount() {
  return buckets.size;
}

// Production defaults. Env values can only tighten or stay inside a safe range.
const authWindowMs = clamp(process.env.AUTH_RATE_WINDOW_MS, 60_000, 60 * 60_000, 15 * 60_000);
const authMax = clamp(process.env.AUTH_RATE_MAX, 5, 20, 10);
const codeMax = clamp(process.env.AUTH_CODE_RATE_MAX, 3, 10, 5);
const apiWindowMs = clamp(process.env.API_RATE_WINDOW_MS, 60_000, 15 * 60_000, 60_000);
const apiMax = clamp(process.env.API_RATE_MAX, 60, 600, 300);

export const authAttemptLimit = rateLimit({ windowMs: authWindowMs, max: authMax });
export const authCodeLimit = rateLimit({ windowMs: authWindowMs, max: codeMax });
export const authenticatedApiLimit = rateLimit({ windowMs: apiWindowMs, max: apiMax });
// Runs before token verification and the user lookup. Token and address budgets
// are separate so a shared NAT does not collapse distinct sessions, while one
// address still cannot force an unbounded number of verify/database calls.
const preAuthMax = clamp(process.env.PRE_AUTH_RATE_MAX, 60, 2000, 1000);
export const preAuthTokenLimit = rateLimit({ windowMs: apiWindowMs, max: apiMax });
export const preAuthAddressLimit = rateLimit({ windowMs: apiWindowMs, max: preAuthMax });

export function clientAddress(req) {
  return req.ip || req.socket?.remoteAddress || "unknown";
}

export function rejectIfLimited(reply, result) {
  const seconds = Math.max(1, Math.ceil((result.retryAfterMs || 1000) / 1000));
  return reply
    .code(429)
    .header("retry-after", String(seconds))
    .send({ error: "Too many attempts. Try again later." });
}

export function tokenFingerprint(token) {
  return crypto.createHash("sha256").update(String(token)).digest("hex").slice(0, 16);
}
