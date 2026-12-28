import {test} from 'node:test';
import assert from 'node:assert/strict';
import {plannerAudience} from '../src/lib/planner.js';

const member = {id:'a', userId:'owner', role:'ADMIN', circleId:'c'};
const helper = {id:'b', userId:'helper', role:'MEMBER', circleId:'c'};
const request = {member, receiver:{id:'dad'}, circleMembers:[helper,member],
  activeRecipientAccesses:[{memberId:'b', recipientId:'dad'}],input:{assigneeId:'helper',title:'Ride'}};
test('assignee must be able to read this receiver',()=>{
  assert.equal(plannerAudience({...request,activeRecipientAccesses:[]}),null);
  assert.equal(plannerAudience({...request,receiver:{id:'mum'}}),null);
  assert.deepEqual(plannerAudience(request).audience,['ADMIN','MEMBER']);
});
test('edits and membership changes invalidate the share preview',()=>{
  const {revision}=plannerAudience(request);
  assert.notEqual(revision,plannerAudience({...request,input:{...request.input,title:'Revised'}}).revision);
  assert.notEqual(revision,plannerAudience({...request,circleMembers:[helper,member,{...member,id:'z',userId:'other'}]}).revision);
});
