import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

if (process.env.NODE_ENV === 'test' && process.env.RUN_PLANNER_DB_TESTS === '1') {
  process.env.AUDIT_REFERENCE_KEY = randomUUID();
  test('PostgreSQL: private briefing, review integrity and independent appointment lifetime', async t => {
    const { PrismaClient } = await import('@prisma/client');
    const { default: Fastify } = await import('fastify');
    const db = new PrismaClient();
    const app = Fastify();
    const [owner, helper, circleId] = [randomUUID(), randomUUID(), randomUUID()];
    t.after(async () => {
      await app.close();
      try {
        await db.careCircle.deleteMany({where:{id:circleId}});
        await db.user.deleteMany({where:{id:{in:[owner,helper]}}});
      } finally { await db.$disconnect(); }
    });
    app.decorate('db', db);
    app.addHook('onRequest', async req => { req.userId = req.headers['x-user']; });
    for (const name of ['tasks','appointments','handoffs'])
      await app.register((await import('../src/routes/'+name+'.js')).default);
    await db.user.createMany({data:[owner,helper].map(id=>({id,name:id,email:id+'@example.invalid',notifAssignments:false}))});
    await db.careCircle.create({data:{id:circleId,name:'Planner fixture',recipientName:'Dad',members:{create:[
      {userId:owner,role:'ADMIN'}, {userId:helper,role:'MEMBER'}
    ]}}});
    const {id:recipientId}=await db.careRecipient.create({data:{name:'Dad',circleId,activationStatus:'PROXY_ACTIVE',isPrimary:true}});
    async function call(method,path,payload,expected,user=owner) {
      const r = await app.inject({method,url:'/circles/'+circleId+'/'+path,payload,headers:{'x-user':user}});
      assert.equal(r.statusCode,expected,path+' '+r.body);
      return r.json();
    }
    const base={title:'Book ride',command:randomUUID(),assigneeId:owner};
    await call('POST','planner/preview',base,400);
    const draft={...base,recipientId};
    await call('POST','planner/preview',{...draft,assigneeId:helper},403);
    const review=await call('POST','planner/preview',draft,200);
    assert.equal(await db.task.count({where:{circleId}}),0);
    const confirmed={...draft,revision:review.revision};
    await call('POST','planner/confirm',{...confirmed,title:'Unexpected edit'},409);
    const task=await call('POST','planner/confirm',confirmed,201);
    await call('POST','planner/confirm',confirmed,409);
    assert.equal(await db.task.count({where:{circleId}}),1);
    const path='briefing/'+recipientId;
    await call('GET',path,undefined,403,helper);
    assert.equal((await call('GET',path,undefined,200)).tasks[0].id,task.id);
    const event=await call('POST','appointments',{title:'Ride',recipientId,startsAt:'2027-01-08T04:30:00Z',
      timeZone:'Asia/Kolkata',needs:['Return trip'],audienceIds:[],taskIds:[task.id]},201);
    assert.deepEqual(event.taskIds,[task.id]);
    assert.deepEqual(await call('GET','appointments',undefined,200,helper),[]);
    await call('DELETE','appointments/'+event.id+'?version='+event.version,undefined,200);
    assert.equal(await db.careEventTask.count({where:{taskId:task.id}}),0);
    assert.equal((await db.task.findUnique({where:{id:task.id}})).dueAt,null);
  });
}
