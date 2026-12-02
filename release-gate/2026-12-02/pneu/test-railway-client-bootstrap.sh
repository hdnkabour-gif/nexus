#!/usr/bin/env bash
# Rehearsal of the PNEU-Client-Migrate bootstrap job against throwaway PostgreSQL 18 databases, using the
# EXACT Railway start command (railway-start-command.sh) through the image's own entrypoint.
# Synthetic passwords generated here; no provider and no Railway contact.
# Usage: IMG=local/pneu-rc:641dcf1 EXPECTED_SHA=<sha> ./test-railway-client-bootstrap.sh [result.json]
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
cd "$(dirname "$0")"
IMG="${IMG:?}"; EXPECTED_SHA="${EXPECTED_SHA:?}"; OUT="${1:-$(mktemp -d)/result.json}"
RUN="pneuboot-$(openssl rand -hex 4)"; PG="$RUN-db"; PG2="$RUN-db2"; WEB="$RUN-web"; LOGS=$(mktemp -d)
port() { python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])'; }
DBP=$(port); DBP2=$(port); APP=$(port)
SPW=$(openssl rand -hex 16); OPW=$(openssl rand -hex 16); APW=$(openssl rand -hex 16)
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
owned() { [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$1" 2>/dev/null)" = "$RUN" ]; }
teardown() { set +e; for c in "$WEB" "$PG" "$PG2"; do owned "$c" && docker rm -f "$c" >/dev/null 2>&1; done; docker volume ls -q --filter "label=nexus.disposable=$RUN" | xargs -r docker volume rm >/dev/null 2>&1; rm -rf "$LOGS"; }
trap teardown EXIT

check "image revision label" "$(docker inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMG")" "$EXPECTED_SHA"
check "image /app/REVISION" "$(docker run --rm --entrypoint cat "$IMG" /app/REVISION)" "$EXPECTED_SHA"
START="$(./railway-start-command.sh)"
check "start command embeds exactly the reviewed file" "$(eval "set -- $START"; printf %s "$3" | sed -E 's/^printf %s ([A-Za-z0-9+\/=]+) \|.*/\1/' | base64 -d | sha256sum | cut -d' ' -f1)" "$(./railway-start-command.sh --sha256)"

pgstart() { docker run -d --name "$1" --label "nexus.disposable=$RUN" -p "127.0.0.1:$2:5432" -e POSTGRES_USER=bootstrap -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=pneu postgres:18 >/dev/null; owned "$1"; local i; for i in $(seq 60); do docker exec "$1" pg_isready -U bootstrap -d pneu >/dev/null 2>&1 && break; sleep 1; done; sleep 2; }
q() { docker exec "$1" psql -U bootstrap -d pneu -tAc "$2"; }
pgstart "$PG" "$DBP"

COMMON=(--network host -e APP_ENV=production -e APP_DEBUG=false -e APP_KEY="base64:$(openssl rand -base64 32)" -e LOG_CHANNEL=stderr -e DB_CONNECTION=pgsql -e DB_HOST=127.0.0.1 -e DB_DATABASE=pneu -e SESSION_DRIVER=database -e QUEUE_CONNECTION=database -e CACHE_STORE=database -e RUN_SCHEDULER=false)
# variant: same job with overriding variables placed BEFORE the start command
jobx() { local label="$1" p="$2"; shift 2; local extra=("$@"); local rc=0
  eval "set -- $START"
  docker run --rm --label "nexus.disposable=$RUN" "${COMMON[@]}" -e DB_PORT="$p" -e DB_USERNAME=pneu_owner -e DB_PASSWORD="$OPW" \
    -e BOOTSTRAP_DB_USER=bootstrap -e BOOTSTRAP_DB_PASSWORD="$SPW" -e MIGRATION_ROLE_PASSWORD="$OPW" -e APP_RUNTIME_ROLE_PASSWORD="$APW" \
    -e RELEASE_ISOLATED_DRILL=1 "${extra[@]}" "$IMG" "$@" >"$LOGS/$label.log" 2>&1 || rc=$?
  echo "$rc"; }
reason() { grep -o 'PNEU_BOOTSTRAP_REFUSED: .*' "$LOGS/$1.log" | head -1 | sed 's/^PNEU_BOOTSTRAP_REFUSED: //'; }
roles() { q "$1" "select count(*) from pg_roles where rolname in ('pneu_owner','pneu_app')"; }

# ---- refusals before any database change (fresh database) -------------------------------------------
check "[refuse] APP_ENV not production" "$(jobx env "$DBP" -e APP_ENV=local)/$(reason env)" "1/incomplete bootstrap configuration"
check "[refuse] loopback host without the drill flag" "$(jobx host "$DBP" -e RELEASE_ISOLATED_DRILL=0)/$(reason host)" "1/database host is not PNEU-Client-DB"
check "[refuse] the legacy PNEU database host" "$(jobx legacy "$DBP" -e RELEASE_ISOLATED_DRILL=0 -e DB_HOST=postgres-ekyj.railway.internal)/$(reason legacy)" "1/database host is not PNEU-Client-DB"
check "[refuse] another private service host" "$(jobx other "$DBP" -e RELEASE_ISOLATED_DRILL=0 -e DB_HOST=pneu-client-web.railway.internal)/$(reason other)" "1/database host is not PNEU-Client-DB"
check "[refuse] placeholder runtime role password" "$(jobx ph "$DBP" -e APP_RUNTIME_ROLE_PASSWORD=ChangeMe-ChangeMe-2026)/$(reason ph)" "1/credentials must be generated values, not placeholders"
check "[refuse] unrendered Railway reference as a password" "$(jobx ref "$DBP" -e 'MIGRATION_ROLE_PASSWORD=${{PNEU-Client-DB.MIGRATION_ROLE_PASSWORD}}' -e 'DB_PASSWORD=${{PNEU-Client-DB.MIGRATION_ROLE_PASSWORD}}')/$(reason ref)" "1/credentials must be generated values, not placeholders"
check "[refuse] low-variety password" "$(jobx low "$DBP" -e APP_RUNTIME_ROLE_PASSWORD=abababababababababab)/$(reason low)" "1/credentials must be generated values, not placeholders"
check "[refuse] placeholder bootstrap password" "$(jobx bph "$DBP" -e BOOTSTRAP_DB_PASSWORD=placeholder-value-123456)/$(reason bph)" "1/credentials must be generated values, not placeholders"
check "[refuse] migration job not running as pneu_owner" "$(jobx user "$DBP" -e DB_USERNAME=pneu_app)/$(reason user)" "1/migration credentials not pinned to the owner role"
check "[refuse] migration password differs from the owner role password" "$(jobx pw "$DBP" -e DB_PASSWORD="x$OPW")/$(reason pw)" "1/migration credentials not pinned to the owner role"
check "[refuse] bootstrap account is one of the application roles" "$(jobx boot "$DBP" -e BOOTSTRAP_DB_USER=pneu_owner)/$(reason boot)" "1/bootstrap must be a distinct DB owner"
check "[refuse] identical role passwords" "$(jobx same "$DBP" -e APP_RUNTIME_ROLE_PASSWORD="$OPW")/$(reason same)" "1/role passwords must be distinct and at least 16 characters"
check "[refuse] missing runtime role password" "$(jobx miss "$DBP" -e APP_RUNTIME_ROLE_PASSWORD=)/$(reason miss)" "1/incomplete bootstrap configuration"
check "[refuse] nothing created by the refused runs" "$(roles "$PG")/$(q "$PG" "select count(*) from information_schema.tables where table_schema='public'")" "0/0"

# ---- first activation on the EMPTY client database -----------------------------------------------------
check "[first] bootstrap job exit code" "$(jobx first "$DBP")" "0"
check "[first] roles created, then migrations and runtime grants verified" "$(grep -c '^PNEU_BOOTSTRAP_ROLES_OK$' "$LOGS/first.log" || true)/$(grep -c '^PNEU_MIGRATIONS_AND_GRANTS_OK applied=[1-9]' "$LOGS/first.log" || true)" "1/1"
check "[first] no role has an elevated attribute or membership" "$(q "$PG" "select count(*) from pg_roles r where rolname in ('pneu_owner','pneu_app') and rolcanlogin and not (rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls) and not exists (select 1 from pg_auth_members m where m.member=r.oid or m.roleid=r.oid)")" "2"
check "[first] database and schema owned by pneu_owner" "$(q "$PG" "select pg_get_userbyid(datdba) from pg_database where datname='pneu'")/$(q "$PG" "select pg_get_userbyid(nspowner) from pg_namespace where nspname='public'")" "pneu_owner/pneu_owner"
check "[first] application tables owned by pneu_owner only" "$(q "$PG" "select string_agg(distinct tableowner, ',') from pg_tables where schemaname='public'")" "pneu_owner"
check "[first] migrations applied = migration files in the image" "$(q "$PG" "select count(*) from migrations")" "$(docker run --rm --entrypoint sh "$IMG" -c 'ls /app/database/migrations/*.php | wc -l')"
rt() { docker exec -e PGPASSWORD="$APW" "$PG" psql -h 127.0.0.1 -U pneu_app -d "${2:-pneu}" -tAc "$1" >/dev/null 2>&1 && echo allowed || echo refused; }
check "[runtime] pneu_app cannot create a table" "$(rt 'create table x(id int)')" "refused"
check "[runtime] pneu_app cannot write the migration history" "$(rt "insert into migrations(migration,batch) values ('x',99)")/$(rt 'delete from migrations')" "refused/refused"
check "[runtime] pneu_app can read and write application data" "$(rt 'select count(*) from users')/$(rt "update users set name=name where false")" "allowed/allowed"
check "[runtime] pneu_app cannot connect to the postgres database" "$(rt 'select 1' postgres)" "refused"
check "[runtime] a role without credentials (PUBLIC) cannot connect" "$(q "$PG" "select has_database_privilege('public','pneu','CONNECT')::text")" "false"
check "[secrets] no password appears in any job log" "$(cat "$LOGS"/*.log | grep -cF -e "$SPW" -e "$OPW" -e "$APW" || true)" "0"

# ---- the web service as the runtime role, then a restart ---------------------------------------------
docker volume create --label "nexus.disposable=$RUN" "$RUN-storage" >/dev/null
web() { docker rm -f "$WEB" >/dev/null 2>&1 || true
  docker run -d --name "$WEB" --label "nexus.disposable=$RUN" "${COMMON[@]}" -e DB_PORT="$DBP" -e DB_USERNAME=pneu_app -e DB_PASSWORD="$APW" \
    -e APP_URL="http://127.0.0.1:$APP" -e PORT="$APP" -e FILESYSTEM_DISK=local -e MAIL_MAILER=log -e BACKUP_DISK=backups_local \
    -e OWNER_NAME=TEST -e OWNER_EMAIL=owner.boot@example.test -e "OWNER_PASSWORD=Pg-$(openssl rand -hex 10)-Aa9!" \
    -v "$RUN-storage:/app/storage/app" "$IMG" web >/dev/null
  local i; for i in $(seq 120); do docker inspect -f '{{.State.Running}}' "$WEB" | grep -q true || { echo "exited:$(docker inspect -f '{{.State.ExitCode}}' "$WEB")"; return; }
    [ "$(curl -s --noproxy '*' -o /dev/null -w %{http_code} "http://127.0.0.1:$APP/up")" = 200 ] && { echo up; return; }; sleep 2; done; echo timeout; }
check "[web] serves as pneu_app after the job (entrypoint migrate is a no-op)" "$(web)" "up"
check "[web] boot steps ran: secure-receipts safe=yes" "$(docker logs "$WEB" 2>&1 | grep -c 'SECURE_RECEIPTS .*safe=yes')" "1"
docker restart "$WEB" >/dev/null; sleep 3; R=""; for i in $(seq 60); do [ "$(curl -s --noproxy '*' -o /dev/null -w %{http_code} "http://127.0.0.1:$APP/up")" = 200 ] && { R=up; break; }; sleep 2; done
check "[web] restart serves again" "$R" "up"
check "[web] exactly one owner account" "$(q "$PG" "select count(*) from users")" "1"
docker rm -f "$WEB" >/dev/null

# ---- re-run (redeploy of the job) and tampered states -------------------------------------------------
check "[rerun] second job run is accepted and idempotent" "$(jobx rerun "$DBP")/$(grep -c '^PNEU_MIGRATIONS_AND_GRANTS_OK' "$LOGS/rerun.log" || true)/$(roles "$PG")" "0/1/2"
q "$PG" "alter role pneu_app createdb" >/dev/null
check "[refuse] existing runtime role with an elevated attribute" "$(jobx elevated "$DBP")/$(reason elevated)" "1/unexpected existing role/ownership state"
q "$PG" "alter role pneu_app nocreatedb" >/dev/null
q "$PG" "grant pneu_owner to pneu_app" >/dev/null
check "[refuse] runtime role made a member of the owner role" "$(jobx member "$DBP")/$(reason member)" "1/unexpected existing role/ownership state"
q "$PG" "revoke pneu_owner from pneu_app" >/dev/null
check "[rerun] accepted again once the state is restored" "$(jobx rerun2 "$DBP")" "0"

# ---- a non-empty database without the roles (e.g. a legacy or wrong target) --------------------------
pgstart "$PG2" "$DBP2"
q "$PG2" "create table legacy_customers(id int)" >/dev/null
check "[refuse] non-empty database without the roles" "$(jobx nonempty "$DBP2")/$(reason nonempty)" "1/refusing bootstrap on a non-empty or unexpected database"
check "[refuse] nothing created on the non-empty database" "$(roles "$PG2")/$(q "$PG2" "select count(*) from information_schema.tables where table_schema='public'")" "0/1"
check "[secrets] no password appears in any job log (all runs)" "$(cat "$LOGS"/*.log | grep -cF -e "$SPW" -e "$OPW" -e "$APW" || true)" "0"

python3 - "$OUT" "$FAILED" "$IMG" "$EXPECTED_SHA" "$(./railway-start-command.sh --sha256)" "${ASSERTS[@]}" <<'PY'
import json,sys
out,failed,img,sha,php,*a=sys.argv[1:]
json.dump({"rehearsal":"pneu-railway-client-bootstrap","image":img,"revision":sha,"bootstrap_php_sha256":php,
  "postgres":"18 (throwaway containers)","ok":failed=="0","assertions":[json.loads(x) for x in a]},open(out,"w"),indent=1)
PY
echo "result: $OUT ok=$([ $FAILED = 0 ] && echo true || echo false)"; [ $FAILED = 0 ]
