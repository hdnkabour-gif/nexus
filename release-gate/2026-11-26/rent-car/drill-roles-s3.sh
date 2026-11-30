#!/usr/bin/env bash
# RENT CAR final-head drill (fail-closed, synthetic data, local PostgreSQL 16, no Railway, no cloud):
#  - separated roles: migrations as rent_owner; server, synthetic books and backup as rent_app (DML only);
#  - encrypted backup with the S3 off-site path against a LOCAL S3-compatible stand-in (moto), then the
#    app's own backup-drill restores from that off-site copy into a new database and proves it;
#  - negative checks on the runtime role.
# Usage: REPO=/path/rent-car-app (built) MOTO=/path/moto_server ./drill-roles-s3.sh [result.json]
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
# SAFETY (pre-activation review 2026-11-30): this older script uses fixed database/role names and DROPs them
# on the local cluster. It must never run against a shared or live server. Prefer
# release-gate/2026-11-30/rent-car/prod-pg18.sh (its own throwaway container, no DROP). To run this one, you
# must attest the exact throwaway cluster: RENT_DRILL_DISPOSABLE_CLUSTER=<system_identifier of that cluster>
# (SELECT system_identifier FROM pg_control_system()), and the cluster must be local (unix socket).
SYSID="$(su postgres -c "psql -tAc 'select system_identifier from pg_control_system()'" 2>/dev/null || true)"
[ -n "${RENT_DRILL_DISPOSABLE_CLUSTER:-}" ] && [ "$RENT_DRILL_DISPOSABLE_CLUSTER" = "$SYSID" ] || { echo "REFUSED: attest the throwaway cluster with RENT_DRILL_DISPOSABLE_CLUSTER=<its system_identifier>; use 2026-11-30/rent-car/prod-pg18.sh instead" >&2; exit 2; }
for d in $(su postgres -c "psql -tAc \"select datname from pg_database where not datistemplate and datname not in ('postgres','rent_drill_dev','rent_other_dev') and datname !~ '^(fleetora_|nexus_|tijara|amz)'\""); do echo "REFUSED: unexpected database [$d] on this cluster: not a throwaway cluster" >&2; exit 2; done
REPO="${REPO:?}"; MOTO="${MOTO:?}"; OUT="${1:-$(mktemp -d)/result.json}"; S="$REPO/server"
W="$(mktemp -d)"; chmod 700 "$W"; HERE="$(cd "$(dirname "$0")" && pwd)"
OPW=$(openssl rand -hex 16); APW=$(openssl rand -hex 16); DPW=$(openssl rand -hex 16); export BACKUP_PASSPHRASE="drill-$(openssl rand -hex 16)"
DB=rent_drill_dev; PORT=18097; S3PORT=5097
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
PSQL() { su postgres -c "psql -v ON_ERROR_STOP=1 -q $*"; }
cleanup() { kill $SRV $MPID 2>/dev/null || true; rm -f "$S/.drill-drive.mjs"; su postgres -c "psql -q -c 'DROP DATABASE IF EXISTS $DB WITH (FORCE)' -c 'DROP DATABASE IF EXISTS rent_other_dev WITH (FORCE)' -c 'DROP ROLE IF EXISTS rent_app' -c 'DROP ROLE IF EXISTS rent_owner' -c 'DROP ROLE IF EXISTS rent_drill_admin'" >/dev/null 2>&1 || true; mkdir -p /tmp/claude-0/rc-last && chmod 700 /tmp/claude-0/rc-last && { cp "$W"/*.out /tmp/claude-0/rc-last/ 2>/dev/null || true; }; rm -rf "$W"; }
SRV=""; MPID=""; trap cleanup EXIT; cleanup; W="$(mktemp -d)"; chmod 700 "$W"
PSQL -c "\"CREATE ROLE rent_owner LOGIN PASSWORD '$OPW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS\"" -c "\"CREATE ROLE rent_app LOGIN PASSWORD '$APW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS\"" -c "\"CREATE ROLE rent_drill_admin LOGIN PASSWORD '$DPW' CREATEDB NOSUPERUSER\"" -c "\"CREATE DATABASE $DB OWNER rent_owner\"" -c "\"REVOKE CONNECT ON DATABASE $DB FROM PUBLIC\"" -c "\"GRANT CONNECT ON DATABASE $DB TO rent_owner, rent_app\""
su postgres -c "psql -v ON_ERROR_STOP=1 -q -d $DB -c 'ALTER SCHEMA public OWNER TO rent_owner' -c 'REVOKE CREATE ON SCHEMA public FROM PUBLIC' -c 'GRANT USAGE ON SCHEMA public TO rent_app'"
OWNER_URL="postgres://rent_owner:$OPW@127.0.0.1:5432/$DB"; APP_URL="postgres://rent_app:$APW@127.0.0.1:5432/$DB"
psql "$OWNER_URL" -v ON_ERROR_STOP=1 -q -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT,INSERT,UPDATE,DELETE ON TABLES TO rent_app" -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE,SELECT ON SEQUENCES TO rent_app"
# 1. migrations as the OWNER role only
MIG=0; (cd "$S" && DATABASE_URL="$OWNER_URL" NODE_ENV=production node dist/src/scripts/migrate.js) > "$W/mig.out" 2>&1 || MIG=$?
check "migrations applied by the owner role" "$MIG" "0"
MIG2=0; (cd "$S" && DATABASE_URL="$APP_URL" NODE_ENV=production node dist/src/scripts/migrate.js) > "$W/mig2.out" 2>&1 || MIG2=$?
check "runtime role cannot run migrations (schema rights are the owner's; preDeploy must use the owner URL)" "$([ "$MIG2" -ne 0 ] && echo refused || echo ran)" "refused"
# 2. synthetic company + server + books, all as the RUNTIME role
(cd "$S" && DATABASE_URL="$APP_URL" NODE_ENV=development npx tsx src/scripts/seed-dev.ts) > "$W/seed.out" 2>&1
mkdir -p "$W/files"
! curl -fs --noproxy '*' "http://127.0.0.1:$PORT/api/health/db" >/dev/null 2>&1 || { echo "FATAL: port $PORT already in use" >&2; exit 1; }
cd "$S"; DATABASE_URL="$APP_URL" NODE_ENV=development HOST=127.0.0.1 PORT=$PORT STORAGE_DIR="$W/files" APP_ORIGINS="http://127.0.0.1:$PORT" COOKIE_SECURE=false WEB_DIST_DIR=../web/dist node dist/src/index.js > "$W/server.out" 2>&1 & SRV=$!; cd "$HERE"
for i in $(seq 60); do curl -fs --noproxy '*' "http://127.0.0.1:$PORT/api/health/db" >/dev/null 2>&1 && break; sleep 1; done
cp "$HERE/../../2026-11-20/rent-car/drive.mjs" "$S/.drill-drive.mjs"   # resolves pg from the server workspace
DRV=0; (cd "$S" && BASE="http://127.0.0.1:$PORT" DATABASE_URL="$APP_URL" SEED_OUT="$W/seed.out" NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 node ./.drill-drive.mjs) > "$W/drive.out" 2>&1 || DRV=$?; rm -f "$S/.drill-drive.mjs"
check "synthetic books written through the API as the runtime role" "$DRV" "0"
kill $SRV; wait $SRV 2>/dev/null || true; SRV=""
# 3. encrypted backup, off-site = local S3-compatible stand-in
"$MOTO" -H 127.0.0.1 -p $S3PORT > "$W/moto.out" 2>&1 & MPID=$!; sleep 3
export OFFSITE_KIND=s3 OFFSITE_S3_ENDPOINT="http://127.0.0.1:$S3PORT" OFFSITE_S3_REGION=us-east-1 OFFSITE_S3_BUCKET=fleetora-drill OFFSITE_S3_PREFIX=drill/ OFFSITE_S3_FORCE_PATH_STYLE=true OFFSITE_S3_ACCESS_KEY_ID=testkey OFFSITE_S3_SECRET_ACCESS_KEY=testsecret BACKUP_OFFSITE_REQUIRED=true BACKUP_KEEP_LOCAL=false NO_PROXY=127.0.0.1,localhost
"$(dirname "$MOTO")/python" -c "import boto3;boto3.client('s3',endpoint_url='http://127.0.0.1:$S3PORT',aws_access_key_id='testkey',aws_secret_access_key='testsecret',region_name='us-east-1').create_bucket(Bucket='fleetora-drill')"
BK=0; (cd "$S" && DATABASE_URL="$APP_URL" NODE_ENV=production STORAGE_DIR="$W/files" BACKUP_DIR="$W/backups" node dist/src/scripts/backup.js) > "$W/backup.out" 2>&1 || BK=$?
check "encrypted backup as the runtime role, copied off-site (required)" "$BK" "0"
OBJ=$("$(dirname "$MOTO")/python" -c "import boto3;r=boto3.client('s3',endpoint_url='http://127.0.0.1:$S3PORT',aws_access_key_id='testkey',aws_secret_access_key='testsecret',region_name='us-east-1').list_objects_v2(Bucket='fleetora-drill');print(r.get('KeyCount',0))")
check "objects present off-site" "$([ "$OBJ" -gt 0 ] && echo yes || echo no)" "yes"
PLAIN=$(grep -c "COPY public" -r "$W/backups" 2>/dev/null || true); check "no plaintext SQL in the local staging copy" "${PLAIN:-0}" "0"
# 4. the app's own drill: off-site -> verify -> NEW database -> prove -> drop
DR=0; (cd "$S" && DRILL_ADMIN_DATABASE_URL="postgres://rent_drill_admin:$DPW@127.0.0.1:5432/postgres" DRILL_REPORT="$W/drill.json" NODE_ENV=production node dist/src/scripts/backup-drill.js) > "$W/drill.out" 2>&1 || DR=$?
check "backup-drill from the off-site copy proves the restore" "$DR" "0"
check "drill report ok" "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("ok"))' "$W/drill.json")" "True"
# 5. negatives on the runtime role
N() { psql "$APP_URL" -tAc "$1" >/dev/null 2>&1 && echo allowed || echo refused; }
check "runtime CREATE TABLE" "$(N 'create table x(id int)')" "refused"
check "runtime DROP TABLE" "$(N 'drop table payments')" "refused"
check "runtime ALTER TABLE" "$(N 'alter table payments add column x int')" "refused"
check "runtime TRUNCATE" "$(N 'truncate payments cascade')" "refused"
check "payments exist (books written)" "$(psql "$APP_URL" -tAc 'select count(*)>0 from payments')" "t"
check "runtime UPDATE on append-only payments" "$(N 'update payments set amount_cents=1')" "refused"
su postgres -c "psql -q -c 'CREATE DATABASE rent_other_dev' -c 'REVOKE CONNECT ON DATABASE rent_other_dev FROM PUBLIC'"
check "runtime connect to another database (CONNECT revoked from PUBLIC)" "$(psql "postgres://rent_app:$APW@127.0.0.1:5432/rent_other_dev" -tAc 'select 1' >/dev/null 2>&1 && echo allowed || echo refused)" "refused"
check "runtime role attributes (super,createdb,createrole,bypassrls)" "$(su postgres -c "psql -tAc \"select rolsuper||','||rolcreatedb||','||rolcreaterole||','||rolbypassrls from pg_roles where rolname='rent_app'\"")" "false,false,false,false"
cp "$W/drill.json" "${OUT%.json}-drill-report.json"
python3 - "$OUT" "$FAILED" "${ASSERTS[@]}" <<'PY'
import json,sys
out,failed,*a=sys.argv[1:]
json.dump({"rehearsal":"rent-car-final-head-roles-s3","postgres":"16","offsite":"local S3-compatible stand-in (moto), not real R2","ok":failed=="0","assertions":[json.loads(x) for x in a]},open(out,"w"),indent=1)
PY
echo "result: $OUT ok=$([ $FAILED = 0 ] && echo true || echo false)"; [ $FAILED = 0 ]
