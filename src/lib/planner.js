import { createHash } from 'node:crypto';
import { canViewTask } from './access.js';

export function plannerAudience({ member, receiver, circleMembers, activeRecipientAccesses, input }) {
  const task = { circleId: member.circleId, assigneeId: input.assigneeId, creatorId: member.userId };
  const visible = circleMembers.filter(candidate => canViewTask({
    member: candidate, userId: candidate.userId, task, receiver,
    accessGrant: activeRecipientAccesses.find(g => g.memberId === candidate.id && g.recipientId === receiver.id)
  })).sort((a,b) => a.id.localeCompare(b.id));
  if (!visible.some(m => m.userId === task.assigneeId)) return null;
  const people = visible.map(m => [m.id, m.userId, m.role, m.user?.name]);
  const revision = createHash('sha256').update(JSON.stringify([
    task, receiver.id, receiver.name, receiver.activationStatus, people, input
  ])).digest('hex');
  return {revision, audience: visible.map(m => m.user?.name || m.role)};
}
