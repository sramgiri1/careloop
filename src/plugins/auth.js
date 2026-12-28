import fp from "fastify-plugin";
import { verifyAccessToken } from "../lib/auth.js";
import {
  authenticatedApiLimit,
  clientAddress,
  preAuthAddressLimit,
  preAuthTokenLimit,
  rejectIfLimited,
  tokenFingerprint,
} from "../lib/rate-limit.js";

export default fp(async function auth(app) {
  app.decorateRequest("auth", null);
  app.decorateRequest("userId", null);

  app.addHook("onRequest", async (req, reply) => {
    // Include redirects and public authentication responses as well as care data.
    reply.header("Cache-Control", "no-store");
    reply.header("Referrer-Policy", "no-referrer");
    if (req.routeOptions?.config?.public) return;
    const authorization = req.headers.authorization;
    if (!authorization?.startsWith("Bearer ")) {
      return reply.code(401).send({ error: "Authorization bearer token required" });
    }

    const token = authorization.slice("Bearer ".length).trim();
    if (!token) {
      return reply.code(401).send({ error: "Authorization bearer token required" });
    }

    // Bound the expensive verify and user lookup before either runs.
    // A shared address does not collapse distinct tokens; one address still
    // cannot force an unbounded number of authorization lookups.
    const address = clientAddress(req);
    const byToken = preAuthTokenLimit("pre-auth-token", tokenFingerprint(token));
    if (byToken.limited) return rejectIfLimited(reply, byToken);
    const byAddress = preAuthAddressLimit("pre-auth-address", address);
    if (byAddress.limited) return rejectIfLimited(reply, byAddress);

    try {
      const auth = await verifyAccessToken(token);
      if (!auth.userId) {
        return reply.code(401).send({ error: "Invalid access token" });
      }
      const user = await app.db.user.findUnique({
        where: { id: auth.userId },
      });
      if (!user || user.deletionRequestedAt) {
        return reply.code(401).send({ error: "Invalid access token" });
      }
      if ((user.authVersion ?? 0) !== (auth.tokenVersion ?? 0)) {
        return reply.code(401).send({ error: "Access token has been revoked" });
      }
      const limited = authenticatedApiLimit("api", auth.userId);
      if (limited.limited) return rejectIfLimited(reply, limited);
      req.auth = auth;
      req.userId = auth.userId;
    } catch {
      return reply.code(401).send({ error: "Invalid or expired access token" });
    }
  });
});
