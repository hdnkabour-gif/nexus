// One-shot, production activation only: apply V3 with admin connection, then attest
// a distinct unprivileged runtime role. Never rotate existing credentials automatically.
import {readFile} from 'node:fs/promises';
import pg from 'pg';
import {importKnowledge} from '../lib/knowledge-store.js';
import {checkRuntimePrivileges} from '../lib/db-privileges.js';

const e=process.env;
const role='nexus_runtime';
const require=(condition,label)=>{if(!condition)throw Error(label)};
let admin,runtime;
const grantMap={
 nexus_owner_credentials:'SELECT,INSERT,UPDATE',
 nexus_sessions:'SELECT,INSERT,UPDATE,DELETE',
 nexus_audit:'SELECT,INSERT',
 nexus_observations:'SELECT,INSERT',
 nexus_connections:'SELECT,INSERT,UPDATE,DELETE',
 nexus_job_receipts:'SELECT,INSERT,UPDATE',
 nexus_knowledge_revisions:'SELECT,INSERT',
 nexus_task_observation_history:'SELECT,INSERT',
 nexus_github_budget:'SELECT,INSERT,UPDATE'
};
try{
 const synthetic=e.NEXUS_ACTIVATION_MODE==='synthetic';
 require(synthetic||e.NEXUS_ACTIVATION_MODE==='pre-v3','invalid activation mode');
 const source=new URL(e.NEXUS_DATABASE_URL);
 const target=new URL(e.NEXUS_RUNTIME_DATABASE_URL);
 const db=e.NEXUS_ACTIVATION_DB_NAME;
 const password=decodeURIComponent(target.password);
 require(['postgres:','postgresql:'].includes(source.protocol)&&source.protocol===target.protocol&&source.hostname===e.NEXUS_ACTIVATION_DB_HOST&&(source.hostname.endsWith('.railway.internal')||(synthetic&&source.hostname==='127.0.0.1'))&&source.hostname===target.hostname&&(source.port||'5432')===(target.port||'5432')&&decodeURIComponent(source.pathname.slice(1))===db&&source.pathname===target.pathname&&db&&!['postgres','template0','template1'].includes(db)&&decodeURIComponent(target.username)===role&&decodeURIComponent(source.username)!==role,'private database identity');
 require(/^[a-f0-9]{48,128}$/.test(password)&&new Set(password).size>=10,'runtime secret must be independently generated hex');
 require(password!==decodeURIComponent(source.password),'distinct credentials required');
 admin=new pg.Client({connectionString:source.toString(),connectionTimeoutMillis:5000,statement_timeout:120000});
 await admin.connect();
 await admin.query('BEGIN');
 try{
  await admin.query('SELECT pg_advisory_xact_lock(497321,20261117)');
  const {rows:[id]}=await admin.query("SELECT current_database() AS db,current_setting('server_version_num')::int AS version,pg_is_in_recovery() AS replica,(SELECT rolsuper FROM pg_roles WHERE rolname=current_user) AS superuser");
  require(id.db===db&&id.version>=180000&&id.version<190000&&!id.replica&&id.superuser,'unexpected migration authority');
  const {rows:existing}=await admin.query("SELECT tablename FROM pg_tables WHERE schemaname='public'");
  require(existing.length>=6&&existing.every(x=>Object.hasOwn(grantMap,x.tablename)),'unexpected database tables');
  const {rows:[prior]}=await admin.query("SELECT rolcanlogin,rolsuper,rolcreatedb,rolcreaterole,rolreplication,rolbypassrls,(SELECT count(*) FROM pg_auth_members WHERE member=pg_roles.oid) AS memberships FROM pg_roles WHERE rolname=$1",[role]);
  if(!prior){
   const {rows:[{ddl}]}=await admin.query("SELECT format('CREATE ROLE %I LOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L',$1::text,$2::text) AS ddl",[role,password]);
   await admin.query(ddl);
  }else require(prior.rolcanlogin&&!prior.rolsuper&&!prior.rolcreatedb&&!prior.rolcreaterole&&!prior.rolreplication&&!prior.rolbypassrls&&Number(prior.memberships)===0,'existing role has unexpected privileges');
  await admin.query(await readFile(new URL('../db/schema.sql',import.meta.url),'utf8'));
  await importKnowledge(admin);
  const {rows:[{ddl}]}=await admin.query("SELECT format('GRANT CONNECT ON DATABASE %I TO nexus_runtime',current_database()) AS ddl");
  await admin.query(ddl);
  await admin.query('REVOKE ALL ON SCHEMA public FROM nexus_runtime');
  await admin.query('GRANT USAGE ON SCHEMA public TO nexus_runtime');
  for(const [table,privileges] of Object.entries(grantMap)){
   await admin.query('REVOKE ALL ON TABLE public.'+table+' FROM nexus_runtime');
   await admin.query('GRANT '+privileges+' ON TABLE public.'+table+' TO nexus_runtime');
  }
  // Identity sequences used by audited inserts; no broad grants on other schemas.
  await admin.query('GRANT USAGE,SELECT ON ALL SEQUENCES IN SCHEMA public TO nexus_runtime');
  // No PUBLIC grant should accidentally allow mutable history or schema DDL.
  const {rows:[p]}=await admin.query("SELECT has_schema_privilege('nexus_runtime','public','CREATE') AS schema_create,has_database_privilege('nexus_runtime',current_database(),'CREATE') AS database_create");
  require(!p.schema_create&&!p.database_create,'inherited DDL privilege');
  await admin.query('COMMIT');
 }catch(err){await admin.query('ROLLBACK').catch(()=>{});throw err;}
 runtime=new pg.Client({connectionString:target.toString(),connectionTimeoutMillis:5000,statement_timeout:15000});
 await runtime.connect();
 const p=await checkRuntimePrivileges(runtime);
 require(p.ok&&p.role===role,'runtime history privilege check');
 for(const table of Object.keys(grantMap)){
   const {rows:[x]}=await runtime.query("SELECT has_table_privilege(current_user,$1,'SELECT') AS readable,has_table_privilege(current_user,$1,'INSERT') AS insertable,has_table_privilege(current_user,$1,'UPDATE') AS updatable,has_table_privilege(current_user,$1,'DELETE') AS deletable,has_table_privilege(current_user,$1,'TRUNCATE') AS truncatable,pg_get_userbyid(c.relowner)=current_user AS owned FROM pg_class c WHERE c.oid=$1::regclass",['public.'+table]);
   const allowed=grantMap[table].split(',');
   require(x&&x.readable&&x.insertable&&x.updatable===allowed.includes('UPDATE')&&x.deletable===allowed.includes('DELETE')&&!x.truncatable&&!x.owned,'runtime table privilege mismatch');
 }
 const {rows:[{n}]}=await runtime.query('SELECT count(*)::int AS n FROM nexus_knowledge_revisions');
 require(n>0,'knowledge import empty');
 console.log('NEXUS_V3_ROLE_GATE_PASS');
}catch(err){
 const known=['invalid activation mode','private database identity','runtime secret must be independently generated hex','distinct credentials required','unexpected migration authority','unexpected database tables','existing role has unexpected privileges','inherited DDL privilege','runtime history privilege check','runtime table privilege mismatch','knowledge import empty'];
 console.error('NEXUS_V3_ROLE_GATE_REFUSED '+(known.includes(err.message)?err.message:'operation failed (details withheld)'));
 process.exitCode=1;
}finally{
 if(runtime)await runtime.end().catch(()=>{});
 if(admin)await admin.end().catch(()=>{});
}
