import { createHash, randomBytes, timingSafeEqual } from "node:crypto";

// Single API process. A restart or a different worker requires a fresh sign-in.
// Neither provider tokens nor the app verifier are retained.
function temporaryStore(ttl) {
  const entries = new Map();
  return {
    put(key, value) {
      if (entries.size >= 4096) throw new Error("Sign-in temporarily unavailable");
      const timer = setTimeout(() => entries.delete(key), ttl);
      timer.unref();
      entries.set(key, { value, expires: Date.now() + ttl, timer });
    },
    take(key) {
      const entry = entries.get(key);
      if (!entry) throw new Error("Invalid sign-in");
      entries.delete(key);
      clearTimeout(entry.timer);
      if (Date.now() >= entry.expires) throw new Error("Expired sign-in");
      return entry.value;
    },
  };
}

export function oauthGrants() {
  const pending = temporaryStore(5 * 60_000);
  const grants = temporaryStore(60_000);
  return {
    start(state, challenge, method) {
      if (method !== "S256" || typeof challenge !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(challenge)) {
        throw new Error("S256 proof required");
      }
      pending.put(state, challenge);
    },
    consumeState: pending.take,
    issue(provider, challenge, { providerUserId, name, email }) {
      if (!providerUserId) throw new Error("Missing verified identity");
      const code = randomBytes(32).toString("base64url");
      grants.put(code, { provider, challenge, profile: { providerUserId, name, email } });
      return code;
    },
    redeem(provider, code, verifier) {
      const grant = grants.take(code);
      if (grant.provider !== provider || typeof verifier !== "string" || !/^[A-Za-z0-9._~-]{43,128}$/.test(verifier)) {
        throw new Error("Invalid sign-in");
      }
      const proof = createHash("sha256").update(verifier).digest("base64url");
      if (!timingSafeEqual(Buffer.from(proof), Buffer.from(grant.challenge))) throw new Error("Invalid sign-in");
      return grant.profile;
    },
  };
}
