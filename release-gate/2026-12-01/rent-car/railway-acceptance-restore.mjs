// One-time acceptance restore of the exact pre-customer-data commercial backup.
import { spawnSync } from 'node:child_process';
import pg from 'pg';
const e=process.env;
const expected='fleetora-backup-20261201-221637-504';
const refuse=(s)=>{throw Error(s)};
let pool;
try{
  if(e.RELEASE_START_MODE!=='acceptance-restore'||e.NODE_ENV!=='production'||e.OFFSITE_KIND!=='s3'||e.OFFSITE_S3_BUCKET!=='fleetora-client-backups'||(e.OFFSITE_S3_PREFIX||'').replace(/\/$/,'')!=='rent-client-v1'||e.OFFSITE_S3_ENDPOINT!=='https://5454d0860025fd1cef09dd6e5456a634.r2.cloudflarestorage.com'||!e.BACKUP_PASSPHRASE||!e.CLIENT_DB_HOST?.endsWith('.railway.internal'))refuse('configuration');
  const u=new URL(e.DATABASE_URL);
  if(u.hostname!==e.CLIENT_DB_HOST||decodeURIComponent(u.pathname.slice(1))!==e.CLIENT_DB_NAME||decodeURIComponent(u.username)!=='rc_app'||e.BOOTSTRAP_DB_USER==='rc_app'||e.BOOTSTRAP_DB_USER==='rc_owner')refuse('database scope');
  pool=new pg.Pool({connectionString:e.DATABASE_URL,connectionTimeoutMillis:5000,query_timeout:5000});
  const {rows:[r]}=await pool.query("SELECT current_database() AS db,current_user AS role,EXISTS(SELECT 1 FROM backup_runs WHERE folder_name=$1 AND ok AND encrypted AND offsite_ok AND offsite_kind='s3') AS backup, EXISTS(SELECT 1 FROM backup_drills WHERE backup_name=$1 AND ok AND source='offsite') AS recorded",[expected]);
  if(r.db!==e.CLIENT_DB_NAME||r.role!=='rc_app'||!r.backup)refuse('backup evidence or identity');
  if(r.recorded){console.log('COMMERCIAL_RESTORE_ALREADY_PROVEN');}
  else{
    const admin=new URL('postgresql://localhost/postgres');admin.hostname=e.CLIENT_DB_HOST;admin.port=e.CLIENT_DB_PORT||'5432';admin.username=e.BOOTSTRAP_DB_USER;admin.password=e.BOOTSTRAP_DB_PASSWORD;
    const child=spawnSync('node',['server/dist/src/scripts/backup-drill.js','--backup',expected],{env:{...e,DRILL_ADMIN_DATABASE_URL:admin.toString(),DRILL_REPORT:'/tmp/fleetora-acceptance-result.json'},stdio:'ignore',timeout:240000});
    const {rows:[v]}=await pool.query("SELECT ok,files_verified,negative_checks_passed,negative_checks_total FROM backup_drills WHERE backup_name=$1 AND source='offsite' ORDER BY id DESC LIMIT 1",[expected]);
    if(child.status!==0||v?.ok!==true||v.negative_checks_passed!==v.negative_checks_total)refuse('restore or evidence failed');
    console.log('COMMERCIAL_RESTORE_PROVEN');
  }
}catch(err){console.error('ACCEPTANCE_RESTORE_REFUSED: '+(['configuration','database scope','backup evidence or identity','restore or evidence failed'].includes(err?.message)?err.message:'operation failed (details suppressed)'));process.exitCode=1}
finally{if(pool)await pool.end()}
