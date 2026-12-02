import test from 'node:test';import assert from 'node:assert/strict';
import {publicProbeTargets,probeHttp,runHttpChecks,latestHttpChecks} from '../lib/public-probes.js';
import {dbQuery,getPool} from '../lib/db.js';
test('only verified domains are in bounded allowlist and sensitive targets omitted',()=>{
 const targets=publicProbeTargets();assert.equal(targets.length,10);
 assert.ok(targets.some(x=>x.app_id==='rent-car'&&x.environment==='commercial'));
 assert.ok(targets.some(x=>x.app_id==='tijara-os'&&x.environment==='staging'));
 for(const x of targets)assert.match(x.host,/^[a-z0-9.-]+\.up\.railway\.app$/);
 assert.ok(!targets.some(x=>x.app_id==='tech-platform'));
});
test('HTTP probe uses fixed https host, manual redirect, no response body',async()=>{
 const target=publicProbeTargets()[0];let url,opts;
 const r=await probeHttp(target,{fetchImpl:async (u,o)=>{url=u;opts=o;return {status:302};},now:(()=>{let x=1000;return()=>x+=21;})()});
 assert.equal(url,'https://'+target.host+'/');
 assert.equal(opts.method,'GET');assert.equal(opts.redirect,'manual');
 assert.equal(r.state,'reachable');assert.equal(r.status_code,302);
 assert.equal(JSON.stringify(r).includes('Set-Cookie'),false);
});
test('network error stays unknown, 502 is a HTTP failure, 401 proves response only',async()=>{
 const t=publicProbeTargets()[0];
 assert.equal((await probeHttp(t,{fetchImpl:async()=>{throw Error('secret');}})).state,'unknown');
 assert.equal((await probeHttp(t,{fetchImpl:async()=>({status:502})})).state,'unreachable');
 assert.equal((await probeHttp(t,{fetchImpl:async()=>({status:401})})).state,'reachable');
});
test('HTTP 404/410 and other client errors are failures, never a reply of a healthy app; 429 is inconclusive',async()=>{
 const t=publicProbeTargets()[0];
 for(const status of [404,410,400,405])assert.equal((await probeHttp(t,{fetchImpl:async()=>({status})})).state,'unreachable',String(status));
 assert.equal((await probeHttp(t,{fetchImpl:async()=>({status:403})})).state,'reachable');
 assert.equal((await probeHttp(t,{fetchImpl:async()=>({status:429})})).state,'unknown');
 assert.equal((await probeHttp(t,{fetchImpl:async()=>({status:200})})).state,'reachable');
});
test('targets carry the dated runtime state; intentionally stopped environments are marked STOPPED',()=>{
 const targets=publicProbeTargets();
 for(const x of targets)assert.ok(['ACTIVE','SCHEDULED','STOPPED','FAILED','UNKNOWN'].includes(x.runtime_state),x.host);
 assert.equal(targets.find(x=>x.app_id==='nexora'&&x.environment==='demo').runtime_state,'STOPPED');
 assert.equal(targets.find(x=>x.app_id==='amanzine'&&x.environment==='staging').runtime_state,'STOPPED');
 assert.equal(targets.find(x=>x.app_id==='alloservix').runtime_state,'ACTIVE');
});
test('arbitrary URL SSRF and re-targeting fail closed',async()=>{
 const t=publicProbeTargets()[0];
 await assert.rejects(()=>probeHttp({...t,host:'localhost'}));
 await assert.rejects(()=>probeHttp({...t,host:'169.254.169.254'}));
});

test('read-only probe observations are saved in isolated CI PostgreSQL, scoped by source and freshness',{
 skip:!(process.env.CI==='true'&&(process.env.NEXUS_DATABASE_URL||'').includes('/nexus_test'))
},async()=>{
 await dbQuery("DELETE FROM nexus_observations WHERE provider='http_public'");
 const results=await runHttpChecks({fetchImpl:async()=>({status:204})});
 assert.equal(results.length,publicProbeTargets().length);
 assert.equal(results.every(r=>r.persisted===true),true);
 assert.equal(results.every(r=>r.status_code===204),true);
 const persisted=await latestHttpChecks();
 assert.equal(persisted.length,publicProbeTargets().length);
 assert.ok(persisted.every(o=>o.state==='reachable'&&!o.stale));
 const rows=await dbQuery("SELECT count(*)::int AS c FROM nexus_observations WHERE provider='http_public'");
 assert.equal(rows.rows[0].c,publicProbeTargets().length);
 await dbQuery("DELETE FROM nexus_observations WHERE provider='http_public'");
 await getPool().end();
});
