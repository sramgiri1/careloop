import test from 'node:test';
import assert from 'node:assert/strict';
import { evaluate } from '../scripts/solo-pilot.mjs';
const activation = {approached:20,closed:20,activated:4,minutes:180};
const paid = {offered:100,days:30,buyers:10,kept:10,renewedActive:6,costCents:7999,paidMonths:16,matured:10};
test('activation counts silence and effort', () => {
  assert.equal(evaluate('activation',activation),'compare-reminders');
  for (const [change,result] of [[{activated:3},'stop-version'],[{minutes:181},'stop-effort'],[{closed:19},'pending'],[{approached:19,closed:19,minutes:150},'reach-incomplete']])
    assert.equal(evaluate('activation',{...activation,...change}),result);
});
test('reject missing, impossible and unrequested fields', () => {
  for(const row of [{}, {...activation,closed:21},{...activation,detail:'x'},{...activation,activated:-1}])
    assert.throws(()=>evaluate('activation',row));
});
test('speed cannot compensate for lost accuracy', () => {
  assert.equal(evaluate('usability',{paired:20,faster:20,correctSolo:18,correctBaseline:19}),'hold');
});
test('touching intervals are inconclusive', () => {
  const row = {soloOnTime:8,soloUnknown:1,soloDue:10,baseOnTime:7,baseUnknown:1,baseDue:10};
  assert.equal(evaluate('field',row).result,'inconclusive');
  assert.equal(evaluate('field',{...row,soloOnTime:9}).result,'consider-paid-test');
});
test('refunds stay in denominator and cost ceiling is exclusive', () => {
  assert.equal(evaluate('paid',paid),'consider-further-study');
  assert.equal(evaluate('paid',{...paid,buyers:11,matured:11}),'stop-offer');
  assert.equal(evaluate('paid',{...paid,costCents:8000}),'stop-offer');
  assert.equal(evaluate('paid',{...paid,matured:9}),'pending');
});
