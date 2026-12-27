import { alias, record } from "./audit.js";

// No HTTP route. Run with an individually issued, time-limited database login.
// Never accept the operator identity from a request or from an email address.
export async function review(db, purpose, caseRef, requestId) {
  if (!["DELETION_QUEUE","TRACE"].includes(purpose) || !caseRef?.trim()) throw new Error("Case and purpose required");
  if (purpose === "TRACE" && !/^[0-9a-f-]{36}$/.test(requestId ?? "")) throw new Error("Request identifier required");
  return db.$transaction(async tx => {
    const [{ login }] = await tx.$queryRaw`SELECT session_user::text AS login`;
    const result = purpose === "DELETION_QUEUE"
      ? await tx.deletionCase.findMany({
          where:{status:"PENDING"}, select:{id:true,requestedAt:true,remaining:true},
          orderBy:{requestedAt:"asc"}, take:100,
        })
      : await tx.auditEntry.findMany({
          where:{requestId}, orderBy:[{recordedAt:"asc"},{id:"asc"}], take:100,
          select:{recordedAt:true,source:true,actorRef:true,actorRole:true,action:true,
            objectRef:true,circleRef:true,category:true,outcome:true,facts:true},
        });
    await record(tx, "audit.review", "oversight", {
      purpose, caseRef:alias("case",caseRef), count:result.length,
    }, {source:"operator",actor:login,objectRef:purpose === "TRACE" ? alias("request",requestId) : null});
    return result;
  });
}
