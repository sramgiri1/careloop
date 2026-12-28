import { alias, record } from "./audit.js";

const isolation = { isolationLevel: "Serializable" };

// A self-service request never transfers authority to a relative. Shared work
// needs a disposition review before deleting a parent record with cascades.
export async function requestDeletion(db, id, authVersion) {
  return db.$transaction(async tx => {
    const user = await tx.user.findUnique({
      where: { id }, include: { identities: { select: { provider: true } } },
    });
    if (!user || user.authVersion !== authVersion || user.deletionRequestedAt) {
      throw Object.assign(new Error("Session changed"), { statusCode: 409 });
    }
    const now = new Date();
    const pending = ["DATABASE", "PROCESSORS", "BACKUPS", "RESPONSE"];
    if (user.identities.some(row => row.provider === "APPLE")) pending.push("APPLE");
    const memberships = await tx.circleMember.findMany({ where: { userId: id } });
    const profiles = await tx.careRecipient.findMany({
      where: { OR: [{ receiverUserId: id }, { proxyAuthorizedById: id }, { consentAttestedById: id }] },
      select: { id: true },
    });
    const contributions = await tx.task.count({ where: { creatorId: id } });
    if (memberships.length || profiles.length || contributions) pending.push("SHARED_REVIEW");
    const ticket = await tx.deletionCase.create({
      select: { id: true, status: true },
      data: { accountId: id, status: "PENDING", remaining: pending },
    });
    await tx.user.update({ where: { id, authVersion }, data: {
      deletionRequestedAt: now, authVersion: { increment: 1 }, pushToken: null,
      notifDigest: false, notifAssignments: false, notifEscalations: false, notificationPreview: "private",
    } });
    await tx.passwordResetCode.deleteMany({ where: { userId: id } });
    await tx.invitation.deleteMany({ where: { OR: [{ email: user.email }, { invitedById: id }, { acceptedById: id }] } });
    await tx.careRecipient.updateMany({
      where:{receiverUserId:id}, data:{caregiverSharingPaused:true},
    });
    await tx.careRecipientAccess.updateMany({
      where: { revokedAt: null, OR: [
        { memberId: { in: memberships.map(m => m.id) } },
        { recipientId: { in: profiles.map(p => p.id) } },
        { grantedById: id },
      ] }, data: { revokedAt: now },
    });
    await tx.taskHandoff.deleteMany({
      where: { OR: [{ helperId: id }, { ownerId: id }, { offeredBy: id }, { acceptedFor: id }] },
    });
    await tx.digestLog.deleteMany({ where: { userId: id } });
    return { receipt: ticket.id, status: ticket.status };
  }, isolation);
}

export async function resolveTarget(db, receipt, target, operator, evidence, retentionDays) {
  if (!operator || !evidence) throw new Error("Operator and evidence reference required");
  return db.$transaction(async tx => {
    const item = await tx.deletionCase.findUniqueOrThrow({ where: { id: receipt } });
    if (item.status !== "PENDING" || !item.remaining.includes(target)) throw new Error("Target not pending");
    const id = item.accountId;
    const remaining = item.remaining.filter(x => x !== target);
    if (target === "DATABASE") {
      if (remaining.some(t => ["SHARED_REVIEW","APPLE"].includes(t))) throw new Error("Resolve shared care and provider first");
      const user = await tx.user.findUniqueOrThrow({ where: { id } });
      if (!user.deletionRequestedAt) throw new Error("Active account");
      const memberships = await tx.circleMember.findMany({ where: { userId: id } });
      for (const member of memberships) {
        const others = await tx.circleMember.findMany({ where: { circleId: member.circleId, userId: { not: id } } });
        if (!others.length || (member.role === "ADMIN" && !others.some(m => m.role === "ADMIN"))) {
          throw new Error("Resolve remaining circle ownership or approved closure before erasure");
        }
      }
      if (await tx.careRecipient.count({ where: { OR: [
        { receiverUserId: id }, { proxyAuthorizedById: id }, { consentAttestedById: id },
      ] } })) throw new Error("Resolve receiver authority first");
      if (await tx.task.count({ where: { creatorId: id } })) throw new Error("Resolve authored tasks first");
      // Removing a membership cascades to appointments the member created.
      const appointment = await tx.careEvent.findFirst({
        where: { creatorMemberId: { in: memberships.map(member => member.id) } },
        select: { creatorMemberId: true },
      });
      if (appointment) throw new Error("Resolve authored appointments before erasure");
      await tx.taskComment.deleteMany({ where: { authorId: id } });
      await tx.event.deleteMany({ where: { actorId: id } });
      await tx.invitation.deleteMany({ where: { email: user.email } });
      await tx.task.updateMany({ where: { assigneeId: id }, data: { assigneeId: null } });
      await tx.task.updateMany({ where: { completedById: id }, data: { completedById: null } });
      await tx.user.delete({ where: { id } });
    } else if (target === "RESPONSE" && remaining.length) {
      throw new Error("Other targets still pending");
    }
    const now = new Date();
    if (!remaining.length && (!Number.isSafeInteger(retentionDays) || retentionDays < 1 || retentionDays > 3650)) {
      throw new Error("Approved response retention in days required");
    }
    await tx.deletionCase.update({ where: { id: receipt }, data: {
      remaining, ...(target === "DATABASE" ? { accountId: null } : {}),
      ...(!remaining.length ? { completedAt: now, status: "COMPLETE",
        expiresAt: new Date(now.getTime() + retentionDays * 86400000) } : {}),
    } });
    await record(tx, "deletion.target", "oversight", { target, evidence: alias("evidence", evidence) },
      { actor: operator, source: "operator", objectRef: alias("deletionCase", receipt) });
    return { remaining };
  }, isolation);
}
