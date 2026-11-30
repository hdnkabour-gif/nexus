#!/usr/bin/env bash
# RENT CAR release test on PostgreSQL 18 with the PRODUCTION image, start command and settings.
# Usage: IMG=local/rentcar-rc:<sha> REPO=/path/rent-car-app@<sha> (built, for seed-dev only) MOTO=/path/moto_server ./prod-pg18.sh [result.json]
# Real R2 (client bucket): R2_ENV=/path/0600-file with OFFSITE_S3_ENDPOINT, OFFSITE_S3_BUCKET, OFFSITE_S3_ACCESS_KEY_ID,
# OFFSITE_S3_SECRET_ACCESS_KEY (and optionally OFFSITE_S3_REGION=auto) replaces the local stand-in; objects go
# under the prefix drill-<run>/ only. The file is read by docker --env-file, never printed.
#
# Isolation (pre-activation review blocker 8): this script creates its OWN throwaway postgres:18 container
# with a unique name, a unique label and a random 127.0.0.1 port. Every connection string is derived from
# that container only, the label is re-checked before anything is destroyed, and NO DROP is issued at all:
# teardown removes only that verified container and its volumes. It cannot touch a shared or live server.
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
IMG="${IMG:?}"; REPO="${REPO:?}"; MOTO="${MOTO:?}"; OUT="${1:-$(mktemp -d)/result.json}"; HERE="$(cd "$(dirname "$0")" && pwd)"
RUN="rcpg18-$(openssl rand -hex 4)"; PG="$RUN-db"; WEB="$RUN-web"; VOL="$RUN-data"
free_port() { python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()'; }
DBP=$(free_port); APP=$(free_port); TLS=$(free_port); S3=$(free_port)
W="$(mktemp -d)"; chmod 700 "$W"; SPW=$(openssl rand -hex 16); OPW=$(openssl rand -hex 16); APW=$(openssl rand -hex 16); MPW="Mg-$(openssl rand -hex 12)-Aa9!"
export BACKUP_PASSPHRASE="drill-$(openssl rand -hex 16)"
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
owned() { [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$1" 2>/dev/null)" = "$RUN" ]; }
teardown() { set +e; kill $TPID $MPID 2>/dev/null; for c in "$WEB" "$PG" "$RUN-db2"; do owned "$c" && docker rm -f "$c" >/dev/null 2>&1; done; docker volume ls -q --filter "label=nexus.disposable=$RUN" | xargs -r docker volume rm >/dev/null 2>&1; rm -rf "$W" "$REPO/server/.drill-drive.mjs"; }
TPID=""; MPID=""; trap teardown EXIT
docker run -d --name "$PG" --label "nexus.disposable=$RUN" -p "127.0.0.1:$DBP:5432" -e POSTGRES_USER=bootstrap -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=rc_test postgres:18 >/dev/null
owned "$PG" || { echo "FATAL: database container is not this run's disposable container" >&2; exit 1; }
for i in $(seq 60); do docker exec "$PG" pg_isready -U bootstrap -d rc_test >/dev/null 2>&1 && break; sleep 1; done; sleep 2
check "throwaway PostgreSQL major version" "$(docker exec "$PG" psql -U bootstrap -d rc_test -tAc 'show server_version_num' | cut -c1-2)" "18"
docker exec -i "$PG" psql -v ON_ERROR_STOP=1 -U bootstrap -d rc_test -q <<SQL
CREATE ROLE rc_owner LOGIN PASSWORD '$OPW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE rc_app LOGIN PASSWORD '$APW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
ALTER DATABASE rc_test OWNER TO rc_owner; ALTER SCHEMA public OWNER TO rc_owner;
REVOKE CREATE ON SCHEMA public FROM PUBLIC; GRANT USAGE ON SCHEMA public TO rc_app;
REVOKE CONNECT ON DATABASE postgres FROM PUBLIC; REVOKE CONNECT ON DATABASE rc_test FROM PUBLIC; GRANT CONNECT ON DATABASE rc_test TO rc_owner, rc_app;
SQL
OWNER_URL="postgres://rc_owner:$OPW@127.0.0.1:$DBP/rc_test"; APP_URL="postgres://rc_app:$APW@127.0.0.1:$DBP/rc_test"; ADMIN_URL="postgres://bootstrap:$SPW@127.0.0.1:$DBP/postgres"
psql "$OWNER_URL" -v ON_ERROR_STOP=1 -q -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT,INSERT,UPDATE,DELETE ON TABLES TO rc_app" -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE,SELECT ON SEQUENCES TO rc_app"
if [ -z "${R2_ENV:-}" ]; then
"$MOTO" -H 127.0.0.1 -p $S3 > "$W/moto.out" 2>&1 & MPID=$!; sleep 3
"$(dirname "$MOTO")/python" -c "import boto3;boto3.client('s3',endpoint_url='http://127.0.0.1:$S3',aws_access_key_id='testkey',aws_secret_access_key='testsecret',region_name='us-east-1').create_bucket(Bucket='fleetora-drill')"
fi
docker volume create --label "nexus.disposable=$RUN" "$VOL" >/dev/null
if [ -n "${R2_ENV:-}" ]; then S3OPT=(--env-file "$R2_ENV" -e OFFSITE_S3_PREFIX="drill-$RUN/" -e HTTPS_PROXY -e HTTP_PROXY); else S3OPT=(-e OFFSITE_S3_ENDPOINT="http://127.0.0.1:$S3" -e OFFSITE_S3_REGION=us-east-1 -e OFFSITE_S3_BUCKET=fleetora-drill -e OFFSITE_S3_PREFIX=release/ -e OFFSITE_S3_FORCE_PATH_STYLE=true -e OFFSITE_S3_ACCESS_KEY_ID=testkey -e OFFSITE_S3_SECRET_ACCESS_KEY=testsecret); fi
COMMON=(--network host -e NODE_ENV=production -e NO_PROXY=127.0.0.1,localhost -e OFFSITE_KIND=s3 "${S3OPT[@]}" -e BACKUP_OFFSITE_REQUIRED=true -e BACKUP_KEEP_LOCAL=false -e BACKUP_DIR=/data/backups -e BACKUP_PASSPHRASE -e STORAGE_DIR=/data/files -v "$VOL:/data")
web_env=(-e DATABASE_URL="$APP_URL" -e HOST=127.0.0.1 -e PORT=$APP -e APP_ORIGINS="https://127.0.0.1:$TLS" -e TRUST_PROXY=true -e WEB_DIST_DIR=../web/dist -e BACKUP_TIMEZONE=Africa/Casablanca)
start_web() { docker rm -f "$WEB" >/dev/null 2>&1 || true; docker run -d --name "$WEB" --label "nexus.disposable=$RUN" "${COMMON[@]}" "${web_env[@]}" "$@" "$IMG" >/dev/null; }
wait_web() { local i; for i in $(seq 60); do docker inspect -f '{{.State.Running}}' "$WEB" 2>/dev/null | grep -q true || { echo "exited:$(docker inspect -f '{{.State.ExitCode}}' "$WEB")"; return; }; curl -fs --noproxy '*' "http://127.0.0.1:$APP/api/health/db" >/dev/null 2>&1 && { echo up; return; }; sleep 1; done; echo timeout; }
# 1. first deploy BEFORE the migration job: the web must refuse (no DDL, no serving)
start_web; R="$(wait_web)"; check "web before the migration job refuses to start" "${R%%:*}" "exited"
check "refusal reason: run the migration job first" "$(docker logs "$WEB" 2>&1 | grep -c 'run the migration job first')" "1"
# 2. migration job with the owner credential only
MJ=0; docker run --rm "${COMMON[@]}" -e MIGRATION_DATABASE_URL="$OWNER_URL" -e RUNTIME_DB_ROLE=rc_app "$IMG" npm run migrate:prod -w server > "$W/mig.out" 2>&1 || MJ=$?
check "migration job (owner role) applies the schema" "$MJ" "0"
RW() { psql "$APP_URL" -tAc "$1" >/dev/null 2>&1 && echo allowed || echo refused; }
check "runtime role cannot INSERT into schema_migrations" "$(RW "insert into schema_migrations(version,name,checksum) values ('9998','forged','x')")" "refused"
check "runtime role cannot UPDATE schema_migrations" "$(RW "update schema_migrations set checksum='x'")" "refused"
check "runtime role cannot DELETE schema_migrations" "$(RW "delete from schema_migrations")" "refused"
check "runtime role can read schema_migrations (start-up check)" "$(RW "select count(*) from schema_migrations")" "allowed"
# 3. the web must refuse if the migration credential is placed on it
start_web -e MIGRATION_DATABASE_URL="$OWNER_URL"; R="$(wait_web)"; check "web with MIGRATION_DATABASE_URL refuses to start" "${R%%:*}" "exited"
# 4. production start (exact image CMD), runtime role, HTTPS, scheduled backup in 2 minutes (local time)
AT=$(TZ=Africa/Casablanca date -d '-1 minutes' +%H:%M)   # slot already passed: the start-up check must catch up
start_web; R="$(wait_web)"; check "production start (npm run start -w server) as the runtime role" "$R" "up"
check "start command did not migrate" "$(docker logs "$WEB" 2>&1 | { grep -c 'Applied:\|Database is up to date' || true; })" "0"
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=127.0.0.1 -keyout "$W/k.pem" -out "$W/c.pem" -days 1 >/dev/null 2>&1
node "$HERE/tls-proxy.mjs" "$W/k.pem" "$W/c.pem" $TLS $APP & TPID=$!; sleep 1
(cd "$REPO/server" && DATABASE_URL="$APP_URL" NODE_ENV=development npx tsx src/scripts/seed-dev.ts) > "$W/seed.out" 2>&1 || { grep -viE "password" "$W/seed.out" | tail -6 >&2; exit 1; }
cp "$HERE/../../2026-11-20/rent-car/drive.mjs" "$REPO/server/.drill-drive.mjs"
DRV=0; (cd "$REPO/server" && BASE="https://127.0.0.1:$TLS" DATABASE_URL="$APP_URL" SEED_OUT="$W/seed.out" NODE_TLS_REJECT_UNAUTHORIZED=0 NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 node ./.drill-drive.mjs) > "$W/drive.out" 2>&1 || DRV=$?; rm -f "$REPO/server/.drill-drive.mjs"
check "synthetic books over HTTPS with secure cookies (production settings)" "$DRV" "0"
MPWD=$(grep 'manager@example.test' "$W/seed.out" | sed -E 's/.*password:[[:space:]]*([^[:space:]]+).*/\1/')
python3 -c 'import json,sys;print(json.dumps({"email":"manager@example.test","password":sys.argv[1]}))' "$MPWD" > "$W/login.json"
SC=$(curl -sk --noproxy '*' -o /dev/null -D - -X POST "https://127.0.0.1:$TLS/api/auth/login" -H 'content-type: application/json' -H 'X-Requested-With: fleetora' --data @"$W/login.json" | tr -d '\r' | grep -i '^set-cookie:' || true)
check "login over HTTPS sets a __Host- session cookie with Secure and HttpOnly" "$(echo "$SC" | grep -i '__Host-' | grep -i 'secure' | grep -ci 'httponly' || true)" "1"
BEFORE=$(psql "$APP_URL" -tAc "select (select count(*) from payments)||'/'||(select count(*) from contracts)||'/'||(select count(*) from expenses)")
# 5. the service was down at the slot AND R2 is unreachable: restart WITH the schedule. The catch-up runs,
#    the local copy is valid but the off-site copy fails (exit 3): that must count as a FAILURE, not success.
if [ -z "${R2_ENV:-}" ]; then
  kill $MPID; wait $MPID 2>/dev/null || true; MPID=""
  start_web -e BACKUP_DAILY_AT="$AT" -e BACKUP_RETRY_MINUTES=1; R="$(wait_web)"; check "restart with a slot passed, R2 down: serves" "$R" "up"
  for i in $(seq 60); do [ "$(psql "$APP_URL" -tAc "select count(*) from backup_runs")" -ge 1 ] && break; sleep 2; done; sleep 3
  check "R2 down: run recorded ok=true (local) but offsite_ok=false" "$(psql "$APP_URL" -tAc "select ok||','||coalesce(offsite_ok::text,'null') from backup_runs order by id desc limit 1")" "true,false"
  check "R2 down: logged as an off-site FAILURE (will retry), not as finished" "$(docker logs "$WEB" 2>&1 | { grep -c 'OFF-SITE copy FAILED' || true; })" "1"
  # R2 comes back; after the retry delay a restart (or the next 5-minute check) must retry and succeed
  "$MOTO" -H 127.0.0.1 -p $S3 > "$W/moto2.out" 2>&1 & MPID=$!; sleep 3
  "$(dirname "$MOTO")/python" -c "import boto3;boto3.client('s3',endpoint_url='http://127.0.0.1:$S3',aws_access_key_id='testkey',aws_secret_access_key='testsecret',region_name='us-east-1').create_bucket(Bucket='fleetora-drill')"
  sleep 65; docker restart "$WEB" >/dev/null; sleep 2; R="$(wait_web)"; check "restart after the retry delay: serves" "$R" "up"
  for i in $(seq 60); do [ "$(psql "$APP_URL" -tAc "select count(*) from backup_runs where offsite_ok")" -ge 1 ] && break; sleep 2; done; sleep 3
  check "R2 back: retried and succeeded (1 failed + 1 full success, attempt counted across the restart)" "$(psql "$APP_URL" -tAc "select count(*) filter (where not coalesce(offsite_ok,false))||'+'||count(*) filter (where ok and encrypted and offsite_ok) from backup_runs")" "1+1"
else
  start_web -e BACKUP_DAILY_AT="$AT"; R="$(wait_web)"; check "restart with a slot already passed: serves" "$R" "up"
fi
for i in $(seq 200); do psql "$APP_URL" -tAc "select count(*) from backup_runs" 2>/dev/null | grep -q '^[1-9]' && break; sleep 2; done
check "missed slot caught up: a scheduled backup finished inside the web service" "$(docker logs "$WEB" 2>&1 | { grep -c 'Daily backup finished' || true; })" "1"
check "latest backup_runs: ok, encrypted, off-site ok" "$(psql "$APP_URL" -tAc "select ok||','||encrypted||','||coalesce(offsite_ok::text,'null') from backup_runs order by id desc limit 1")" "true,true,true"
# 6. restart (redeploy): schema check passes again, data unchanged
RUNS=$(psql "$APP_URL" -tAc "select count(*) from backup_runs")
docker restart "$WEB" >/dev/null; sleep 2; R="$(wait_web)"; check "restart: serves again (schedule kept)" "$R" "up"
sleep 20; check "restart the same day: no second backup (deduplicated through backup_runs)" "$(psql "$APP_URL" -tAc "select count(*) from backup_runs")" "$RUNS"
check "restart: data unchanged (payments/contracts/expenses)" "$(psql "$APP_URL" -tAc "select (select count(*) from payments)||'/'||(select count(*) from contracts)||'/'||(select count(*) from expenses)")" "$BEFORE"
# 7. restore drill from the off-site copy with the image's own tools (pg 18 client), into a NEW database inside the throwaway server
DR=0; docker run --rm "${COMMON[@]}" -e DRILL_ADMIN_DATABASE_URL="$ADMIN_URL" -e DATABASE_URL="$APP_URL" -e DRILL_REPORT=/data/drill.json "$IMG" sh -c 'node server/dist/src/scripts/backup-drill.js && cat /data/drill.json' > "$W/drill.out" 2>&1 || DR=$?
check "backup-drill (image, PG18) restores the off-site copy and proves it" "$DR" "0"
# 8. archive procedure: DOWNLOAD the off-site copy, verify it, restore it into a SECOND throwaway PostgreSQL 18
#    (127.0.0.1 only, never exposed), compare table by table. Same tooling as the old builds (781ab81, 3a2b28b).
PG2="$RUN-db2"; DBP2=$(free_port)
docker run -d --name "$PG2" --label "nexus.disposable=$RUN" -p "127.0.0.1:$DBP2:5432" -e POSTGRES_USER=bootstrap -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=restore_target postgres:18 >/dev/null
owned "$PG2" || exit 1; for i in $(seq 60); do docker exec "$PG2" pg_isready -U bootstrap -d restore_target >/dev/null 2>&1 && break; sleep 1; done; sleep 2
mkdir -p "$W/download"
if [ -n "${R2_ENV:-}" ]; then NOBJ=$(python3 "$HERE/download-offsite.py" "$R2_ENV" x "drill-$RUN/" "$W/download"); else NOBJ=$("$(dirname "$MOTO")/python" "$HERE/download-offsite.py" "http://127.0.0.1:$S3" fleetora-drill release/ "$W/download" testkey testsecret); fi
FOLDER=$(ls "$W/download" | grep '^fleetora-backup-' | sort | tail -1)
check "off-site copy downloaded (objects)" "$([ "${NOBJ:-0}" -gt 2 ] && echo yes || echo no)" "yes"
docker volume create --label "nexus.disposable=$RUN" "$RUN-restore" >/dev/null
VB=0; docker run --rm --network host -e BACKUP_PASSPHRASE -v "$W/download:/dl:ro" "$IMG" node server/dist/src/scripts/verify-backup.js "/dl/$FOLDER" > "$W/verify.out" 2>&1 || VB=$?
check "verify-backup on the downloaded copy" "$VB" "0"
RB=0; docker run --rm --network host -e BACKUP_PASSPHRASE -e NODE_ENV=production -e DATABASE_URL="postgres://bootstrap:$SPW@127.0.0.1:$DBP2/restore_target" -e FLEETORA_RESTORE_TARGET=restore_target -e STORAGE_DIR=/restored/files -v "$RUN-restore:/restored" -v "$W/download:/dl:ro" "$IMG" node server/dist/src/scripts/restore-backup.js "/dl/$FOLDER" > "$W/restore.out" 2>&1 || RB=$?
check "restore-backup into a separate empty PostgreSQL 18 (no public exposure)" "$RB" "0"
CMP() { docker exec "$1" psql -U bootstrap -d "$2" -tAc "select string_agg(t||'='||n,' ' order by t) from (select 'payments' t,(select count(*) from payments) n union all select 'contracts',(select count(*) from contracts) union all select 'expenses',(select count(*) from expenses) union all select 'customers',(select count(*) from customers) union all select 'stored_files',(select count(*) from stored_files) union all select 'schema_migrations',(select count(*) from schema_migrations)) x"; }
check "restored data equals the source (table counts)" "$(CMP "$PG2" restore_target)" "$(CMP "$PG" rc_test)"
NPAY=$(docker exec "$PG2" psql -U bootstrap -d restore_target -tAc "select count(*) from payments"); check "restored payments present" "$([ "$NPAY" -gt 0 ] && echo yes || echo no)" "yes"
owned "$PG2" && docker rm -f "$PG2" >/dev/null
python3 - "$OUT" "$FAILED" "$IMG" "${ASSERTS[@]}" <<'PY'
import json,sys
out,failed,img,*a=sys.argv[1:]
json.dump({"rehearsal":"rent-car-production-pg18","image":img,"postgres":"18 (throwaway container)","offsite":("real R2 (R2_ENV)" if __import__("os").environ.get("R2_ENV") else "local S3-compatible stand-in (moto), not R2"),"ok":failed=="0","assertions":[json.loads(x) for x in a]},open(out,"w"),indent=1)
PY
echo "result: $OUT ok=$([ $FAILED = 0 ] && echo true || echo false)"; [ $FAILED = 0 ]
