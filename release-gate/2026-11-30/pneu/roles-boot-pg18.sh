#!/usr/bin/env bash
# PNEU first deploy and upgrade with SEPARATED accounts, exact images, PostgreSQL 18 (fail-closed).
# Usage: IMG_OLD=local/pneu-rc:ea55329 IMG_NEW=local/pneu-rc:5dae30e ./roles-boot-pg18.sh [result.json]
# Isolation: its OWN throwaway postgres:18 container (unique name + label + random 127.0.0.1 port); the
# label is re-checked before teardown; no DROP is issued; teardown removes only this run's resources.
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
IMG_OLD="${IMG_OLD:?}"; IMG_NEW="${IMG_NEW:?}"; OUT="${1:-$(mktemp -d)/result.json}"
RUN="pneupg18-$(openssl rand -hex 4)"; PG="$RUN-db"; WEB="$RUN-web"
DBP=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])'); APP=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
SPW=$(openssl rand -hex 16); OPW=$(openssl rand -hex 16); APW=$(openssl rand -hex 16)
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
owned() { [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$1" 2>/dev/null)" = "$RUN" ]; }
teardown() { set +e; for c in "$WEB" "$PG"; do owned "$c" && docker rm -f "$c" >/dev/null 2>&1; done; docker volume ls -q --filter "label=nexus.disposable=$RUN" | xargs -r docker volume rm >/dev/null 2>&1; }
trap teardown EXIT
docker run -d --name "$PG" --label "nexus.disposable=$RUN" -p "127.0.0.1:$DBP:5432" -e POSTGRES_USER=bootstrap -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=pneu postgres:18 >/dev/null
owned "$PG" || { echo "FATAL: not this run's disposable database" >&2; exit 1; }
for i in $(seq 60); do docker exec "$PG" pg_isready -U bootstrap -d pneu >/dev/null 2>&1 && break; sleep 1; done; sleep 2
docker exec -i "$PG" psql -v ON_ERROR_STOP=1 -U bootstrap -d pneu -q <<SQL
CREATE ROLE pneu_owner LOGIN PASSWORD '$OPW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE pneu_app LOGIN PASSWORD '$APW' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
ALTER DATABASE pneu OWNER TO pneu_owner; ALTER SCHEMA public OWNER TO pneu_owner;
REVOKE CREATE ON SCHEMA public FROM PUBLIC; GRANT USAGE ON SCHEMA public TO pneu_app;
REVOKE CONNECT ON DATABASE postgres FROM PUBLIC; REVOKE CONNECT ON DATABASE pneu FROM PUBLIC; GRANT CONNECT ON DATABASE pneu TO pneu_owner, pneu_app;
SQL
docker exec -i -e PGPASSWORD="$OPW" "$PG" psql -v ON_ERROR_STOP=1 -h 127.0.0.1 -U pneu_owner -d pneu -q <<SQL
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT,INSERT,UPDATE,DELETE ON TABLES TO pneu_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE,SELECT ON SEQUENCES TO pneu_app;
SQL
docker volume create --label "nexus.disposable=$RUN" "$RUN-storage" >/dev/null
BASE=(--network host -e APP_ENV=production -e APP_DEBUG=false -e APP_KEY="base64:$(openssl rand -base64 32)" -e APP_URL=http://127.0.0.1:$APP -e LOG_CHANNEL=stderr -e DB_CONNECTION=pgsql -e DB_HOST=127.0.0.1 -e DB_PORT=$DBP -e DB_DATABASE=pneu -e SESSION_DRIVER=database -e QUEUE_CONNECTION=database -e CACHE_STORE=database -e FILESYSTEM_DISK=local -e MAIL_MAILER=log -e RUN_SCHEDULER=false -e BACKUP_DISK=backups_local -e PORT=$APP -e OWNER_NAME=TEST -e OWNER_EMAIL=owner.pg18@example.test -e "OWNER_PASSWORD=Pg-$(openssl rand -hex 10)-Aa9!" -v "$RUN-storage:/app/storage/app")
OWNER=(-e DB_USERNAME=pneu_owner -e DB_PASSWORD="$OPW"); RUNTIME=(-e DB_USERNAME=pneu_app -e DB_PASSWORD="$APW")
web() { docker rm -f "$WEB" >/dev/null 2>&1 || true; docker run -d --name "$WEB" --label "nexus.disposable=$RUN" "${BASE[@]}" "${RUNTIME[@]}" "$1" web >/dev/null; local i; for i in $(seq 120); do docker inspect -f '{{.State.Running}}' "$WEB" | grep -q true || { echo "exited:$(docker inspect -f '{{.State.ExitCode}}' "$WEB")"; return; }; [ "$(curl -s --noproxy '*' -o /dev/null -w %{http_code} http://127.0.0.1:$APP/up)" = 200 ] && { echo up; return; }; sleep 2; done; echo timeout; }
job() { docker run --rm "${BASE[@]}" "${OWNER[@]}" "$1" php artisan migrate --force >/dev/null 2>&1 && echo 0 || echo 1; }
check "throwaway PostgreSQL major version" "$(docker exec "$PG" psql -U bootstrap -d pneu -tAc 'show server_version_num' | cut -c1-2)" "18"
# 0. first deploy on an EMPTY database (the clean CLIENT environment): runtime web must refuse
R="$(web "$IMG_NEW")"; check "[first deploy] candidate on an empty database refuses to start as the runtime role" "${R%%:*}" "exited"
check "[first deploy] nothing was created by the runtime role" "$(docker exec "$PG" psql -U bootstrap -d pneu -tAc "select count(*) from information_schema.tables where table_schema='public'")" "0"
# A. upgrade path: the deployed version (old image) installed by the owner migration job
check "[upgrade] old schema installed by the owner migration job ($IMG_OLD)" "$(job "$IMG_OLD")" "0"
R="$(web "$IMG_OLD")"; check "[upgrade] old version serves as the runtime role" "$R" "up"
R="$(web "$IMG_NEW")"; check "[upgrade] candidate refuses to start before its migrations (runtime cannot migrate)" "${R%%:*}" "exited"
check "[upgrade] refusal is a permission error on DDL, not a crash loop of partial changes" "$(docker logs "$WEB" 2>&1 | grep -ciE 'permission denied|insufficient_privilege|42501' | sed 's/^[1-9][0-9]*$/yes/')" "yes"
check "[upgrade] candidate migration job (owner role)" "$(job "$IMG_NEW")" "0"
R="$(web "$IMG_NEW")"; check "[upgrade] candidate serves as the runtime role after its migrations" "$R" "up"
check "[upgrade] boot steps under the runtime role: secure-receipts safe=yes" "$(docker logs "$WEB" 2>&1 | grep -c 'SECURE_RECEIPTS .*safe=yes')" "1"
docker restart "$WEB" >/dev/null; sleep 3; R=""; for i in $(seq 60); do [ "$(curl -s --noproxy '*' -o /dev/null -w %{http_code} http://127.0.0.1:$APP/up)" = 200 ] && { R=up; break; }; sleep 2; done
check "[upgrade] restart: serves again (migrate is a no-op for the runtime role)" "$R" "up"
check "runtime role cannot create tables" "$(docker exec -e PGPASSWORD="$APW" "$PG" psql -h 127.0.0.1 -U pneu_app -d pneu -tAc 'create table x(id int)' >/dev/null 2>&1 && echo allowed || echo refused)" "refused"
check "runtime role cannot connect to another database" "$(docker exec -e PGPASSWORD="$APW" "$PG" psql -h 127.0.0.1 -U pneu_app -d postgres -tAc 'select 1' >/dev/null 2>&1 && echo allowed || echo refused)" "refused"
python3 - "$OUT" "$FAILED" "$IMG_OLD" "$IMG_NEW" "${ASSERTS[@]}" <<'PY'
import json,sys
out,failed,old,new,*a=sys.argv[1:]
json.dump({"rehearsal":"pneu-separated-accounts-boot-pg18","old":old,"new":new,"postgres":"18 (throwaway container)","ok":failed=="0","assertions":[json.loads(x) for x in a]},open(out,"w"),indent=1)
PY
echo "result: $OUT ok=$([ $FAILED = 0 ] && echo true || echo false)"; [ $FAILED = 0 ]
