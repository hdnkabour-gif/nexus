// First CLIENT activation only; do not run on a legacy database.
// Invoked from the exact Fleetora image /app using node --input-type=module -e.
// Two modes: isolated bootstrap/migration job, or runtime-only startup gate.
import pg from 'pg';
import { spawnSync } from 'node:child_process';
import { schemaStatus } from './server/dist/src/db/migrate.js';
const e=process.env, mode=e.RELEASE_START_MODE;
const refuse=(reason)=>{ throw new Error(reason); };
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const host=e.CLIENT_DB_HOST, db=e.CLIENT_DB_NAME;
const port=Number(e.CLIENT_DB_PORT||5432);
const drill=e.RELEASE_ISOLATED_DRILL==='1';
if (!host || !(host.endsWith('.railway.internal') || (drill && host==='127.0.0.1')) || !/^[a-zA-Z0-9_]{1,63}$/.test(db||'') || !Number.isInteger(port)||port<1||port>65535) refuse('invalid private client DB target');
const cfg=(user,password)=>({host,port,database:db,user,password,connectionTimeoutMillis:4000,query_timeout:5000});
function checkUrl(raw,role){
  if(!raw) refuse('missing role-specific database URL');
  const u=new URL(raw);
  if(!['postgres:','postgresql:'].includes(u.protocol)||u.hostname!==host||Number(u.port||5432)!==port||decodeURIComponent(u.pathname.slice(1))!==db||decodeURIComponent(u.username)!==role||!u.password) refuse('database URL not pinned to expected client role/target');
  return decodeURIComponent(u.password);
}
async function connect(config, attempts=90){
  for(let i=0;i<attempts;i++){
    const client=new pg.Client(config);
    try{await client.connect();return client;}catch{await client.end().catch(()=>{});}
    await sleep(2000);
  }
  refuse('private client DB not ready within startup budget');
}
async function runtimeReady(client){
  const {rows:[r]}=await client.query(`SELECT current_user='rc_app' AS role_ok,current_database()=$1 AS db_ok,
    current_setting('server_version_num')::int BETWEEN 180000 AND 189999 AS pg18,
    NOT (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls) AS unprivileged,
    NOT EXISTS (SELECT 1 FROM pg_auth_members WHERE member=pg_roles.oid) AS no_membership,
    NOT has_schema_privilege(current_user,'public','CREATE') AS no_create,
    has_table_privilege(current_user,'public.schema_migrations','SELECT') AS can_read,
    NOT has_table_privilege(current_user,'public.schema_migrations','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') AS history_read_only
    FROM pg_roles WHERE rolname=current_user`,[db]);
  if(!r || !Object.values(r).every(x=>x===true)) return false;
  const s=await schemaStatus(client);
  return s.upToDate;
}
try {
  if(mode==='migrate'){
    if(e.NODE_ENV!=='production'||!e.BOOTSTRAP_DB_USER||!e.BOOTSTRAP_DB_PASSWORD||!e.MIGRATION_ROLE_PASSWORD||!e.APP_RUNTIME_ROLE_PASSWORD||e.RUNTIME_DB_ROLE!=='rc_app') refuse('incomplete bootstrap configuration');
    if(e.BOOTSTRAP_DB_USER==='rc_owner'||e.BOOTSTRAP_DB_USER==='rc_app') refuse('bootstrap must be a distinct DB owner');
    if(checkUrl(e.MIGRATION_DATABASE_URL,'rc_owner')!==e.MIGRATION_ROLE_PASSWORD) refuse('migration URL does not match owner credential');
    const client=await connect(cfg(e.BOOTSTRAP_DB_USER,e.BOOTSTRAP_DB_PASSWORD));
    try {
      const {rows:[identity]}=await client.query(`SELECT current_database() AS db,current_user AS usr,current_setting('server_version_num')::int AS version,pg_is_in_recovery() AS replica`);
      if(identity.db!==db||identity.usr!==e.BOOTSTRAP_DB_USER||identity.version<180000||identity.version>=190000||identity.replica) refuse('unexpected database identity');
      await client.query('BEGIN');
      await client.query('SELECT pg_advisory_xact_lock(72410002)');
      const {rows:[ownership]}=await client.query("SELECT pg_get_userbyid(datdba) AS owner FROM pg_database WHERE datname=current_database()");
      const {rows:[schema]}=await client.query("SELECT pg_get_userbyid(nspowner) AS owner FROM pg_namespace WHERE nspname='public'");
      const {rows:roles}=await client.query("SELECT oid,rolname,rolcanlogin,rolsuper,rolcreatedb,rolcreaterole,rolreplication,rolbypassrls,EXISTS(SELECT 1 FROM pg_auth_members WHERE member=pg_roles.oid) AS member FROM pg_roles WHERE rolname IN ('rc_owner','rc_app')");
      if(roles.length===0){
        const {rows:[nonempty]}=await client.query("SELECT EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind IN ('r','p','v','m','S','f')) AS present");
        if(nonempty.present||ownership.owner!==e.BOOTSTRAP_DB_USER||!['pg_database_owner',e.BOOTSTRAP_DB_USER].includes(schema.owner)) refuse('refusing bootstrap on a non-empty or unexpected database');
        for(const [role,pw] of [['rc_owner',e.MIGRATION_ROLE_PASSWORD],['rc_app',e.APP_RUNTIME_ROLE_PASSWORD]]){
          const {rows:[{ddl}]}=await client.query("SELECT format('CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L',$1::text,$2::text) AS ddl",[role,pw]);
          await client.query(ddl);
        }
        const {rows:[{ddl}]}=await client.query("SELECT format('ALTER DATABASE %I OWNER TO rc_owner',current_database()) AS ddl");
        await client.query(ddl);
        await client.query('ALTER SCHEMA public OWNER TO rc_owner');
      }else if(roles.length!==2||ownership.owner!=='rc_owner'||schema.owner!=='rc_owner'||roles.some(r=>!r.rolcanlogin||r.rolsuper||r.rolcreatedb||r.rolcreaterole||r.rolreplication||r.rolbypassrls||r.member)) refuse('unexpected existing role/ownership state');
      await client.query('REVOKE CREATE ON SCHEMA public FROM PUBLIC');
      const {rows:[{ddl}]}=await client.query("SELECT format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC',current_database()) AS ddl");
      await client.query(ddl);
      await client.query('REVOKE CONNECT ON DATABASE postgres FROM PUBLIC');
      const {rows:[{ddl:grant}]}=await client.query("SELECT format('GRANT CONNECT ON DATABASE %I TO rc_owner, rc_app',current_database()) AS ddl");
      await client.query(grant);
      await client.query('SET LOCAL ROLE rc_owner');
      await client.query('GRANT USAGE ON SCHEMA public TO rc_app');
      // Do not grant default write on schema_migrations; the existing migrator applies
      // all runtime grants atomically, revoking history writes before the runtime gate opens.
      await client.query('COMMIT');
      console.log('CLIENT_BOOTSTRAP_ROLES_OK');
    }catch(err){await client.query('ROLLBACK').catch(()=>{});throw err;}finally{await client.end();}
    const migrationEnv={...e};
    for(const k of ['BOOTSTRAP_DB_USER','BOOTSTRAP_DB_PASSWORD','MIGRATION_ROLE_PASSWORD','APP_RUNTIME_ROLE_PASSWORD','DATABASE_URL']) delete migrationEnv[k];
    const m=spawnSync('npm',['run','migrate:prod','-w','server'],{env:migrationEnv,stdio:'ignore',timeout:240000});
    if(m.status!==0) refuse('migration job failed; runtime remains blocked');
    const runtime=await connect(cfg('rc_app',e.APP_RUNTIME_ROLE_PASSWORD),3);
    try{if(!await runtimeReady(runtime)) refuse('runtime grants or schema not ready');}finally{await runtime.end();}
    console.log('CLIENT_MIGRATIONS_AND_GRANTS_OK');
  }else if(mode==='runtime'){
    if(e.NODE_ENV!=='production'||e.MIGRATION_DATABASE_URL||e.BOOTSTRAP_DB_PASSWORD||e.MIGRATION_ROLE_PASSWORD||e.APP_RUNTIME_ROLE_PASSWORD) refuse('runtime must not hold migration/bootstrap credentials');
    const pw=checkUrl(e.DATABASE_URL,'rc_app');
    let ready=false;
    const limit=drill?Number(e.RELEASE_DRILL_ATTEMPTS||90):90;
    for(let i=0;i<limit;i++){
      let client;
      try{client=await connect(cfg('rc_app',pw),1);ready=await runtimeReady(client);}catch{}finally{if(client)await client.end().catch(()=>{});}
      if(ready)break;
      await sleep(2000);
    }
    if(!ready)refuse('client schema/grants not ready; refusing to serve');
    console.log('CLIENT_RUNTIME_READY');
  }else refuse('invalid startup mode');
}catch(err){
  // Do not echo connection strings, SQL, or provider secrets even on failure.
  const known=['invalid private client DB target','missing role-specific database URL','database URL not pinned to expected client role/target','private client DB not ready within startup budget','incomplete bootstrap configuration','bootstrap must be a distinct DB owner','migration URL does not match owner credential','unexpected database identity','refusing bootstrap on a non-empty or unexpected database','unexpected existing role/ownership state','migration job failed; runtime remains blocked','runtime grants or schema not ready','runtime must not hold migration/bootstrap credentials','client schema/grants not ready; refusing to serve','invalid startup mode'];
  console.error('CLIENT_START_REFUSED: '+(known.includes(err?.message)?err.message:'database or startup operation failed (details suppressed)'));
  process.exitCode=1;
}
