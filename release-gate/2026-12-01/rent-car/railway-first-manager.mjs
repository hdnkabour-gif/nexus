// Commercial first-manager gate, run only after the tested runtime DB/schema gate.
import pg from 'pg';
import { spawnSync } from 'node:child_process';
const e=process.env;
const email=(e.FLEETORA_MANAGER_EMAIL||'').trim().toLowerCase();
const password=e.FLEETORA_MANAGER_PASSWORD||'';
const name=(e.FLEETORA_MANAGER_NAME||'').trim();
if(e.RELEASE_START_MODE!=='runtime'||e.NODE_ENV!=='production'||e.MIGRATION_DATABASE_URL||e.BOOTSTRAP_DB_PASSWORD) throw Error('first-manager gate: runtime credentials only');
const pool=new pg.Pool({connectionString:e.DATABASE_URL,connectionTimeoutMillis:5000,query_timeout:5000});
let client;
try{
  client=await pool.connect();
  await client.query('SELECT pg_advisory_lock(72410003)');
  const {rows:[{n}]}=await client.query('SELECT count(*)::int AS n FROM users');
  if(n===0){
    if(!email||!name||password.length<10||password.length>128||/^(placeholder|change.?me|password|temporary)$/i.test(password)) throw Error('first-manager gate: configure the three manager variables');
    const out=spawnSync('node',['server/dist/src/scripts/create-manager.js'],{env:e,stdio:'ignore',timeout:60000});
    if(out.status!==0)throw Error('first-manager gate: official account creation failed');
  }
  const {rows:[{n:managers}]}=await client.query("SELECT count(*)::int AS n FROM users WHERE role_code='manager'");
  if(managers<1)throw Error('first-manager gate: no manager account');
  if(email){
    const {rows:[{n:match}]}=await client.query("SELECT count(*)::int AS n FROM users WHERE email=$1 AND role_code='manager'",[email]);
    if(match!==1)throw Error('first-manager gate: configured manager does not match existing account');
  }
  console.log('CLIENT_FIRST_MANAGER_READY');
}catch(err){
  console.error('CLIENT_FIRST_MANAGER_REFUSED: '+(String(err?.message).startsWith('first-manager gate:')?err.message:'database operation failed (details suppressed)'));
  process.exitCode=1;
}finally{
  if(client){await client.query('SELECT pg_advisory_unlock(72410003)').catch(()=>{});client.release();}
  await pool.end();
}
