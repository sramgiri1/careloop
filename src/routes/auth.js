import { oauthGrants } from "../lib/oauth-grants.js";
import { Prisma } from "@prisma/client";
import { Resend } from "resend";
import {
  buildOAuthStartUrl,
  exchangeOAuthCode,
  generateNumericCode,
  hashPassword,
  localFallbackAllowed,
  hashValue,
  issueAccessToken,
  normalizeAuthProvider,
  normalizeEmail,
  oauthCallbackRedirect,
  oauthRedirectUri,
  passwordResetExpiry,
  passwordResetMinutes,
  providerFromSlug,
  resolveSocialProfile,
  sanitizeUser,
  verifyOAuthState,
  verifyPassword,
} from "../lib/auth.js";
import { auditPrincipal } from "../lib/audit.js";
import { registerAccount, termsAcceptanceFromPayload } from "../lib/legal.js";
import { authAttemptLimit, authCodeLimit, clientAddress, rejectIfLimited } from "../lib/rate-limit.js";

async function fetchUserWithMemberships(db, id) {
  const user = await db.user.findUnique({
    where: { id },
    include: {
      memberships: { include: { circle: true } },
      identities: true,
    },
  });
  if (!user || user.deletionRequestedAt) throw Object.assign(new Error("Account unavailable"), { statusCode: 403 });
  const pendingInvites = await db.invitation.findMany({
    where: {
      email: user.email,
      status: "PENDING",
    },
    include: {
      circle: { select: { id: true, name: true, recipientName: true, archiveAfterDays: true } },
      invitedBy: { select: { id: true, name: true, email: true } },
    },
    orderBy: { createdAt: "desc" },
  });
  return sanitizeUser({ ...user, pendingInvites });
}

async function authResponse(db, method, userId) {
  auditPrincipal(userId);
  const user = await fetchUserWithMemberships(db, userId);
  return {
    method,
    accessToken: await issueAccessToken(user),
    user,
  };
}

export default async function authRoutes(app) {
  const db = app.db;
  const resend = process.env.RESEND_API_KEY ? new Resend(process.env.RESEND_API_KEY) : null;

  const grants = oauthGrants();
  async function handleOAuthCallback(req, reply) {
    const attempt = authAttemptLimit("oauth-callback", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    try {
      const provider = providerFromSlug(req.params.provider);
      const { state, code, error, user } = req.method === "POST" ? req.body : req.query;
      if (verifyOAuthState(state).provider !== provider) throw new Error("Provider mismatch");
      const challenge = grants.consumeState(state);
      if (error || typeof code !== "string" || !code) throw new Error("Sign-in incomplete");
      const profile = await exchangeOAuthCode(provider, { code, redirectUri: oauthRedirectUri(provider), user });
      return reply.redirect(oauthCallbackRedirect(grants.issue(provider, challenge, profile)));
    } catch {
      return reply.redirect(oauthCallbackRedirect());
    }
  }

  app.get("/auth/oauth/:provider/start", { config: { public: true } }, async (req, reply) => {
    const attempt = authAttemptLimit("oauth-start", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const callbackScheme = req.query?.callback_scheme ?? "careloop";
    if (callbackScheme !== "careloop") return reply.code(400).send({ error: "Invalid OAuth callback scheme" });
    try {
      const provider = providerFromSlug(req.params.provider);
      const url = buildOAuthStartUrl(provider, callbackScheme);
      grants.start(url.searchParams.get("state"), req.query.code_challenge, req.query.code_challenge_method);
      return reply.redirect(url.toString());
    } catch {
      return reply.redirect(oauthCallbackRedirect());
    }
  });

  app.get("/auth/oauth/:provider/callback", { config: { public: true } }, handleOAuthCallback);
  app.post("/auth/oauth/:provider/callback", { config: { public: true } }, handleOAuthCallback);

  app.post("/auth/signup", { config: { public: true } }, async (req, reply) => {
    const attempt = authAttemptLimit("signup", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { email, name, password, phone } = req.body ?? {};
    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail || !name?.trim() || !password || password.trim().length < 8) {
      return reply.code(400).send({ error: "name, email, and password (min 8 chars) are required" });
    }
    const termsAcceptance = termsAcceptanceFromPayload(req.body);
    if (!termsAcceptance) {
      return reply.code(400).send({ error: "Terms and conditions must be accepted before creating an account" });
    }

    try {
      const user = await registerAccount(db, {
          email: normalizedEmail,
          name: name.trim(),
          phone: phone?.trim() || null,
          passwordHash: hashPassword(password),
          ...termsAcceptance,
      }, "PASSWORD");
      return reply.code(201).send(await authResponse(db, "PASSWORD", user.id));
    } catch (err) {
      if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === "P2002") {
        return reply.code(409).send({ error: "Email already exists" });
      }
      throw err;
    }
  });

  app.post("/auth/login", { config: { public: true } }, async (req, reply) => {
    const attempt = authAttemptLimit("login", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { email, password } = req.body ?? {};
    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail || !password) {
      return reply.code(400).send({ error: "email and password are required" });
    }

    const user = await db.user.findUnique({ where: { email: normalizedEmail } });
    if (!user?.passwordHash || !verifyPassword(password, user.passwordHash)) {
      return reply.code(401).send({ error: "Invalid email or password" });
    }

    return reply.send(await authResponse(db, "PASSWORD", user.id));
  });

  app.post("/auth/social", { config: { public: true } }, async (req, reply) => {
    const attempt = authAttemptLimit("social", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { provider, idToken, accessToken, email, name, providerUserId } = req.body ?? {};
    const normalizedProvider = normalizeAuthProvider(provider);
    if (!normalizedProvider) {
      return reply.code(400).send({ error: "provider must be GOOGLE, FACEBOOK, or APPLE" });
    }

    let resolved;
    try {
      resolved = Object.hasOwn(req.body, "exchangeCode") || Object.hasOwn(req.body, "codeVerifier")
        ? grants.redeem(normalizedProvider, req.body.exchangeCode, req.body.codeVerifier)
        : await resolveSocialProfile(normalizedProvider, { idToken, accessToken, email, name, providerUserId });
    } catch {
      return reply.code(401).send({ error: "Unable to verify sign-in" });
    }

    if (!resolved.email) {
      const existingIdentity = await db.authIdentity.findUnique({
        where: {
          provider_providerUserId: {
            provider: normalizedProvider,
            providerUserId: resolved.providerUserId,
          },
        },
      });
      if (!existingIdentity) {
        return reply.code(400).send({ error: "Provider did not return an email for first-time account creation" });
      }
      return reply.send(await authResponse(db, normalizedProvider, existingIdentity.userId));
    }

    const identity = await db.authIdentity.findUnique({
      where: {
        provider_providerUserId: {
          provider: normalizedProvider,
          providerUserId: resolved.providerUserId,
        },
      },
    });

    let userId = identity?.userId;

    if (!userId) {
      const existingUser = await db.user.findUnique({ where: { email: resolved.email } });
      if (existingUser) {
        return reply.code(409).send({ error: "Sign in with your original method before linking another provider." });
      } else {
        const termsAcceptance = termsAcceptanceFromPayload(req.body);
        if (!termsAcceptance) {
          return reply.code(400).send({ error: "Terms and conditions must be accepted before creating an account" });
        }
        const created = await registerAccount(db, {
            email: resolved.email,
            name: resolved.name || resolved.email.split("@")[0],
            ...termsAcceptance,
        }, normalizedProvider);
        userId = created.id;
      }
    }

    auditPrincipal(userId);
    const account = await db.user.findUnique({ where: { id: userId } });
    if (!account || account.deletionRequestedAt) return reply.code(403).send({ error: "Account unavailable" });
    const bound = await db.authIdentity.upsert({
      where: {
        provider_providerUserId: {
          provider: normalizedProvider,
          providerUserId: resolved.providerUserId,
        },
      },
      update: {
        providerEmail: resolved.email || null,
        providerName: resolved.name || null,
      },
      create: {
        provider: normalizedProvider,
        providerUserId: resolved.providerUserId,
        providerEmail: resolved.email || null,
        providerName: resolved.name || null,
        userId,
      },
    });

    if (bound.userId !== userId) return reply.code(409).send({ error: "Sign-in identity changed" });
    // Only the Apple and Google validators require a verified address.
    // Never promote a fixture profile or an address belonging to another account.
    if (!localFallbackAllowed() && ["GOOGLE", "APPLE"].includes(normalizedProvider) &&
        account.email === resolved.email && !account.emailVerifiedAt) {
      await db.user.update({
        where: { id: userId, email: resolved.email, deletionRequestedAt: null },
        data: { emailVerifiedAt: new Date() },
      });
    }
    return reply.send(await authResponse(db, normalizedProvider, userId));
  });

  app.post("/auth/logout", async (req, reply) => {
    await db.user.update({
      where: { id: req.userId },
      data: { pushToken: null, notificationPreview: "private", authVersion: { increment: 1 } },
    });
    return reply.send({ loggedOut: true });
  });

  app.post("/auth/forgot-password/request", { config: { public: true } }, async (req, reply) => {
    const attempt = authCodeLimit("reset-request", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { email } = req.body ?? {};
    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail) return reply.code(400).send({ error: "email is required" });

    const user = await db.user.findUnique({ where: { email: normalizedEmail } });
    if (!user || user.deletionRequestedAt) {
      return reply.send({ sent: true, expiresInMinutes: passwordResetMinutes() });
    }

    await db.passwordResetCode.updateMany({
      where: { userId: user.id, consumedAt: null },
      data: { consumedAt: new Date() },
    });

    const code = generateNumericCode(6);
    const issued = await db.passwordResetCode.create({
      data: {
        userId: user.id,
        codeHash: hashValue(code),
        expiresAt: passwordResetExpiry(),
      },
    });

    if (resend && user.email) {
      const delivery = await resend.emails.send({
        from: "CareLoop <care@updates.careloop.app>",
        to: user.email,
        subject: "Your CareLoop password reset code",
        html: `<p>Your CareLoop reset code is <strong>${code}</strong>.</p><p>It expires in ${passwordResetMinutes()} minutes.</p>`,
      });
      if (delivery.data?.id && !delivery.error) {
        await db.passwordResetCode.updateMany({
          where: { id: issued.id, consumedAt: null }, data: { emailDispatchedAt: new Date() },
        });
      }
    }

    return reply.send({
      sent: true,
      expiresInMinutes: passwordResetMinutes(),
      debugCode: resend || !localFallbackAllowed() ? undefined : code,
    });
  });

  app.post("/auth/forgot-password/verify", { config: { public: true } }, async (req, reply) => {
    const attempt = authCodeLimit("reset-verify", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { email, code } = req.body ?? {};
    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail || !code) {
      return reply.code(400).send({ error: "email and code are required" });
    }

    const user = await db.user.findUnique({ where: { email: normalizedEmail } });
    if (!user || user.deletionRequestedAt) return reply.code(401).send({ error: "Invalid or expired code" });

    const reset = await db.passwordResetCode.findFirst({
      where: {
        userId: user.id,
        consumedAt: null,
        expiresAt: { gt: new Date() },
      },
      orderBy: { createdAt: "desc" },
    });

    if (!reset || (!localFallbackAllowed() && !reset.emailDispatchedAt) || reset.codeHash !== hashValue(code)) {
      return reply.code(401).send({ error: "Invalid or expired code" });
    }

    return reply.send({ verified: true });
  });

  app.post("/auth/forgot-password/reset", { config: { public: true } }, async (req, reply) => {
    const attempt = authCodeLimit("reset-complete", clientAddress(req));
    if (attempt.limited) return rejectIfLimited(reply, attempt);
    const { email, code, password } = req.body ?? {};
    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail || !code || !password || password.trim().length < 8) {
      return reply.code(400).send({ error: "email, code, and password (min 8 chars) are required" });
    }

    const user = await db.user.findUnique({ where: { email: normalizedEmail } });
    if (!user || user.deletionRequestedAt) return reply.code(401).send({ error: "Invalid or expired code" });

    const reset = await db.passwordResetCode.findFirst({
      where: {
        userId: user.id,
        consumedAt: null,
        expiresAt: { gt: new Date() },
      },
      orderBy: { createdAt: "desc" },
    });

    if (!reset || (!localFallbackAllowed() && !reset.emailDispatchedAt) || reset.codeHash !== hashValue(code)) {
      return reply.code(401).send({ error: "Invalid or expired code" });
    }

    auditPrincipal(user.id);
    const changed = await db.$transaction(async (tx) => {
      // Claim this exact, still-valid code before changing the password.
      const now = new Date();
      const claim = await tx.passwordResetCode.updateMany({
        where: { id: reset.id, userId: user.id, consumedAt: null, expiresAt: { gt: now } },
        data: { consumedAt: now },
      });
      if (claim.count !== 1) return false;
      await tx.user.update({
        where: { id: user.id },
        data: {
          passwordHash: hashPassword(password),
          ...(reset.emailDispatchedAt && !localFallbackAllowed() ? { emailVerifiedAt: now } : {}),
          authVersion: { increment: 1 },
        },
      });
      await tx.passwordResetCode.updateMany({
        where: { userId: user.id, consumedAt: null },
        data: { consumedAt: new Date() },
      });
      return true;
    });
    if (!changed) return reply.code(401).send({ error: "Invalid or expired code" });
    return reply.send({ reset: true });
  });
}
