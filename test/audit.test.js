import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createHash, randomUUID } from "node:crypto";
import { ACTIVE_TERMS_VERSION, termsDigest, termsAcceptanceFromPayload } from "../src/lib/legal.js";
import { auditedClient, alias, expireEvidence, installAudit, recoverRevocations } from "../src/lib/audit.js";
import { review } from "../src/lib/audit-review.js";
import { resolveTarget } from "../src/lib/deletion.js";

process.env.AUTH_TOKEN_SECRET = randomUUID() + randomUUID();
test("terms archive matches the iOS document and omitted revisions fail closed", () => {
  const source = readFileSync("ios/CareLoop/Views/Shared/LegalTermsView.swift","utf8");
  const sections = Array.from(source.matchAll(/title: "(.*?)",\s+body: "(.*?)"/g), m => m[1]+"\n"+m[2]);
  assert.ok(source.includes('effectiveDate = "May 28, 2026"'));
  assert.ok(source.includes('termsVersion = "'+ACTIVE_TERMS_VERSION+'"'));
  assert.equal(createHash("sha256").update("CareLoop Terms & Conditions\nEffective May 28, 2026\n\n"+sections.join("\n\n")+"\n").digest("hex"),termsDigest);
  for (const termsVersion of [undefined,null,""," ","old"]) {
    assert.equal(termsAcceptanceFromPayload({ acceptedTerms:true, termsVersion }),null);
  }
});

if (process.env.NODE_ENV === "test" && process.env.RUN_PLANNER_DB_TESTS === "1") {
  test("PostgreSQL: audit atomicity, scope, receipts, deletion and expiry", async t => {
    const { PrismaClient } = await import("@prisma/client");
    const { default: Fastify } = await import("fastify");
    const { issueAccessToken } = await import("../src/lib/auth.js");
    const raw = new PrismaClient();
    const proxy = auditedClient(raw);
    const app = Fastify();
    const circleId = randomUUID(), email = randomUUID()+"@example.invalid";
    const receiverUserId = randomUUID(), helper = randomUUID(), name = "Synthetic-"+randomUUID();
    t.after(async () => {
      await app.close();
      await raw.careCircle.deleteMany({ where: { id:circleId } });
      await raw.user.deleteMany({ where: { OR: [{email},{id:helper},{id:receiverUserId}] } });
      await raw.$disconnect();
    });
    app.decorate("db",proxy);
    installAudit(app,raw);
    await app.register((await import("../src/plugins/auth.js")).default);
    for (const route of ["auth","privacy","circles","users"])
      await app.register((await import("../src/routes/"+route+".js")).default);
    let token;
    async function call(method,url,payload,expected,bearer=token) {
      const response = await app.inject({method,url,payload,headers:bearer ? {authorization:"Bearer "+bearer}:{}});
      assert.equal(response.statusCode,expected,method+" "+url+" "+response.statusCode);
      return response.body ? response.json() : null;
    }
    const signup = { email,name,password:randomUUID(),acceptedTerms:true,termsVersion:ACTIVE_TERMS_VERSION };
    await call("POST","/auth/signup",{...signup,termsVersion:""},400);
    const signed = await call("POST","/auth/signup",signup,201);
    token = signed.accessToken;
    const id = signed.user.id;
    const own = alias("user",id);
    await call("POST","/users",{},410);
    await call("POST","/privacy/agreements",{ acceptedTerms:true, termsVersion:ACTIVE_TERMS_VERSION },200);
    const receipts = await call("GET","/privacy/agreements",undefined,200);
    assert.equal(receipts.length,1);
    assert.match(receipts[0].digest,/^[a-f0-9]{64}$/);
    const other = await raw.user.create({ data:{ id:helper,email:helper+"@example.invalid",name:"synthetic" } });
    const otherToken = await issueAccessToken(other);
    await raw.careCircle.create({data:{id:circleId,name,recipientName:name,members:{create:[
      {userId:id,role:"ADMIN"},{userId:helper,role:"MEMBER"},
    ]}}});
    const member = await raw.circleMember.findFirstOrThrow({ where:{circleId,userId:helper} });
    const receiverUser = await raw.user.create({data:{id:receiverUserId,name,email:receiverUserId+"@example.invalid"}});
    const receiverToken = await issueAccessToken(receiverUser);
    await raw.circleMember.create({data:{circleId,userId:receiverUserId,role:"RECIPIENT"}});
    const receiver = await raw.careRecipient.create({ data:{circleId,name,receiverUserId,activationStatus:"ACTIVE"} });
    const path = "/circles/"+circleId+"/members/"+member.id+"/recipient-access/"+receiver.id;
    await call("PUT",path,{},403,otherToken);
    await assert.rejects(proxy.$transaction(async tx => {
      await tx.careRecipientAccess.create({data:{memberId:member.id,recipientId:receiver.id}});
      throw new Error("Rollback");
    }),/Rollback/);
    assert.equal(await raw.careRecipientAccess.count({where:{memberId:member.id}}),0);
    const grant = await call("PUT",path,{},200);
    await call("PUT",path,{},200);
    await call("DELETE",path,undefined,204);
    const next = await call("PUT",path,{},200);
    assert.notEqual(next.grantedAt,grant.grantedAt);
    assert.equal(await raw.event.count({ where:{circleId,type:"RECIPIENT_ACCESS_GRANTED"} }),2);
    assert.equal(await raw.event.count({ where:{circleId,type:"RECIPIENT_ACCESS_REVOKED"} }),1);
    await call("GET","/circles/"+circleId+"/events",undefined,200);
    const sharing = {recipientId:receiver.id,paused:true};
    await call("POST","/privacy/sharing",sharing,404,otherToken);
    const list = () => call("GET","/privacy/sharing",undefined,200,receiverToken);
    assert.equal((await list())[0].caregivers.length,1);
    await call("POST","/privacy/sharing",sharing,200,receiverToken);
    await call("PUT",path,{},403);
    assert.equal((await list())[0].caregivers.length,0);
    await call("POST","/privacy/sharing",{...sharing,paused:false},200,receiverToken);
    assert.equal((await list())[0].caregivers.length,0);
    await call("PUT",path,{},200);
    // Simulate a database refusing access evidence. Revoke into the recovery
    // queue, fail a new grant closed, then reconcile exactly once.
    const constraint = "audit_fault_" + randomUUID().replaceAll("-","");
    const scope = alias("careCircle",circleId);
    await raw.$executeRawUnsafe('ALTER TABLE "AuditEntry" ADD CONSTRAINT "' + constraint +
      '" CHECK ("circleRef" IS DISTINCT FROM ' + "'" + scope + "'" +
      ' OR action NOT LIKE ' + "'careRecipientAccess.%'" + ') NOT VALID');
    try {
      await call("DELETE",path,undefined,204);
      assert.equal(await raw.auditRecovery.count({ where:{circleRef:scope} }),1);
      await call("PUT",path,{},500);
      assert.equal(await raw.careRecipientAccess.count({where:{memberId:member.id,revokedAt:null}}),0);
    } finally {
      await raw.$executeRawUnsafe('ALTER TABLE "AuditEntry" DROP CONSTRAINT "'+constraint+'"');
    }
    await recoverRevocations(raw);
    await recoverRevocations(raw);
    assert.equal(await raw.auditRecovery.count({ where:{circleRef:scope} }),0);
    const exported = await call("POST","/privacy/export",{},200);
    assert.equal(exported.account.email,email);
    assert.equal(exported.account.passwordHash,undefined);
    assert.deepEqual(exported.memberships.map(row => row.circle), [{ id:circleId, name }]);
    const receipt = await raw.auditEntry.findFirstOrThrow({
      where: { actorRef:own, action:"POST /privacy/export", outcome:"response" },
    });
    assert.deepEqual(receipt.facts, {status:200});
    assert.equal(receipt.source,"api");
    await call("DELETE","/circles/"+circleId,undefined,204);
    const afterRemoval = await call("POST","/privacy/export",{},200);
    assert.deepEqual(afterRemoval.memberships, []);
    const rows = await raw.auditEntry.findMany({ where:{circleRef: alias("careCircle",circleId)} });
    assert.equal(rows.filter(e => e.action.startsWith("careRecipientAccess.")).length,5);
    assert.ok(rows.some(e => e.actorRef===own && e.facts.active===false && e.facts.before.active===true && e.actorRole==="ADMIN"));
    assert.ok(rows.some(e => e.outcome==="denied" && e.actorRef===alias("user",helper)));
    assert.ok(rows.some(e => e.category==="read" && e.actorRef===own));
    const sample = rows[0];
    await assert.rejects(raw.auditEntry.update({where:{id:sample.id},data:{source:"changed"}}));
    await assert.rejects(raw.auditEntry.delete({where:{id:sample.id}}));
    await call("POST","/privacy/delete-account",{accountId:helper,confirmation:"DELETE"},400);
    const ticket = await call("POST","/privacy/delete-account",{accountId:id,confirmation:"DELETE"},202);
    await call("GET","/users/me",undefined,401);
    await call("POST","/auth/login",{email,password:signup.password},403);
    assert.equal(ticket.status,"PENDING");
    await assert.rejects(review(raw,"TRACE","",sample.requestId),/Case/);
    const pending = await review(raw,"DELETION_QUEUE","test-ticket");
    assert.ok(pending.some(item => item.id === ticket.receipt));
    assert.ok(pending.every(item => !Object.hasOwn(item,"accountId")));
    const trace = await review(raw,"TRACE","test-ticket",sample.requestId);
    assert.ok(trace.length > 0);
    assert.ok(await raw.auditEntry.count({where:{action:"audit.review",objectRef:alias("request",sample.requestId)}}));
    const resolve = target => resolveTarget(raw,ticket.receipt,target,"test-operator","test-reference",730);
    await assert.rejects(resolve("RESPONSE"),/still pending/);
    for (const target of ["DATABASE","PROCESSORS","BACKUPS","RESPONSE"]) await resolve(target);
    assert.equal(await raw.user.count({where:{id}}),0);
    assert.equal(await raw.agreementReceipt.count({where:{userId:id}}),0);
    const item = await raw.deletionCase.findUniqueOrThrow({where:{id:ticket.receipt}});
    assert.equal(item.accountId,null);
    assert.equal(item.status,"COMPLETE");
    const evidence = JSON.stringify(await raw.auditEntry.findMany({where:{actorRef:own}}));
    for (const canary of [email,signup.password,name,id,token,circleId]) assert.ok(!evidence.includes(canary));
    const expired = await raw.auditEntry.create({data:{...sample,id:randomUUID(),expiresAt:new Date(0)}});
    await expireEvidence(raw);
    assert.equal(await raw.auditEntry.count({where:{id:expired.id}}),0);
    assert.equal(await raw.auditEntry.count({where:{id:sample.id}}),1);
  });
}
