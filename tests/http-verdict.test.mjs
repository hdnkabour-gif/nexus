import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {httpStateFromStatus,effectiveHttpState,observationVerdict,runtimeStateIndex,runtimeStateView,RUNTIME_STATES} from '../lib/http-verdict.js';

test('status classification: 2xx/3xx and auth walls reply; 404 and other client errors fail; 429 and garbage are unknown',()=>{
 for(const s of [200,204,301,302,304,401,403])assert.equal(httpStateFromStatus(s),'reachable',String(s));
 for(const s of [400,404,405,410,451,500,502,503,504])assert.equal(httpStateFromStatus(s),'unreachable',String(s));
 for(const s of [429,99,600,NaN,undefined,'200'])assert.equal(httpStateFromStatus(s),'unknown',String(s));
});
test('stored status code wins over a stored state (older rows)',()=>{
 assert.equal(effectiveHttpState({state:'reachable',status_code:404}),'unreachable');
 assert.equal(effectiveHttpState({state:'reachable',status_code:null}),'reachable');
 assert.equal(effectiveHttpState({state:'bogus'}),'unknown');
 assert.equal(effectiveHttpState(null),'unknown');
});
test('verdicts never call a 404 or a stopped service healthy',()=>{
 const fresh={state:'unreachable',status_code:404,stale:false};
 assert.deepEqual(observationVerdict(fresh,'ACTIVE').kind,'error');
 assert.match(observationVerdict(fresh,'ACTIVE').label,/404/);
 assert.equal(observationVerdict(fresh,'STOPPED').kind,'stopped');
 assert.equal(observationVerdict(fresh,'STOPPED').tone,'not_connected');
 assert.equal(observationVerdict({state:'reachable',status_code:200,stale:false},'STOPPED').tone,'warning');
 assert.equal(observationVerdict({state:'reachable',status_code:200,stale:true},'ACTIVE').kind,'unknown');
 assert.equal(observationVerdict(null,'ACTIVE').kind,'unknown');
 assert.equal(observationVerdict({state:'reachable',status_code:302,stale:false},'ACTIVE').kind,'response');
 for(const s of RUNTIME_STATES)assert.notEqual(observationVerdict(fresh,s).tone,'connected');
});
test('runtime states come from the dated inventory, case-insensitive on environment, UNKNOWN by default',()=>{
 const inv=JSON.parse(readFileSync(new URL('../registry/resource-inventory.v1.json',import.meta.url),'utf8'));
 const of=runtimeStateIndex(inv.records);
 assert.equal(of('nexora','demo'),'STOPPED');
 assert.equal(of('amanzine','staging'),'STOPPED');
 assert.equal(of('amanzine','amanzine'),'ACTIVE');
 assert.equal(of('tech-platform','production'),'UNKNOWN');
 assert.equal(runtimeStateIndex([{app_id:'x',environment:'e',runtime_state:'weird'}])('x','e'),'UNKNOWN');
 for(const r of inv.records){
  assert.ok(RUNTIME_STATES.includes(r.runtime_state),r.app_id+'/'+r.environment);
  const sum=Object.values(r.state_counts).reduce((a,b)=>a+b,0);
  assert.equal(sum,r.services,'state counts cover every service: '+r.app_id+'/'+r.environment);
  if(r.runtime_state==='STOPPED')assert.equal(r.state_counts.ACTIVE+r.state_counts.SCHEDULED,0,'a STOPPED record has no running service');
 }
 assert.equal(runtimeStateView('STOPPED').label,'متوقف عمداً');
 assert.equal(runtimeStateView('ACTIVE').tone,'connected');
 assert.equal(runtimeStateView('nope').tone,'unknown');
});
