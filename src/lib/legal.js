export const ACTIVE_TERMS_VERSION = "careloop-terms-2026-05-28";

export function termsAcceptanceFromPayload(payload = {}) {
  if (payload.acceptedTerms !== true) return null;
  const version = typeof payload.termsVersion === "string" ? payload.termsVersion.trim() : "";
  if (version !== ACTIVE_TERMS_VERSION) return null;
  return {
    termsAcceptedAt: new Date(),
    termsAcceptedVersion: version,
  };
}

// Canonical copy: ios/CareLoop/Views/Shared/LegalTermsView.swift at af3782f.
// The release test recomputes this from all section titles and bodies.
export const termsDigest = "73500c703c9af54c4e1bf3a9d5c9607de8a1ae64253a58a4338906a28a75ce2a";

export function saveAcceptance(tx, user, method) {
  return tx.agreementReceipt.create({ data: {
    userId: user.id, version: ACTIVE_TERMS_VERSION, locale: "en",
    acceptedAt: user.termsAcceptedAt, digest: termsDigest, method,
  } });
}

export async function registerAccount(db, data, method) {
  return db.$transaction(async tx => {
    const user = await tx.user.create({ data });
    await saveAcceptance(tx, user, method);
    return user;
  });
}
