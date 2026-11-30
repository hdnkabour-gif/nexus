#!/usr/bin/env bash
# PNEU real-R2 round trip + backup-failure alert with the CLIENT bucket key and real SMTP (fail-closed).
# Usage: IMG=local/pneu-rc:5dae30e ENV_FILE=/path/0600-file ./r2-roundtrip-smtp.sh [result.json]
# ENV_FILE (never printed, never committed) holds: BACKUP_S3_ENDPOINT, BACKUP_S3_REGION=auto, BACKUP_S3_BUCKET
# (mouhim-client-backups), BACKUP_S3_KEY, BACKUP_S3_SECRET, BACKUP_S3_PATH_STYLE=true, BACKUP_ARCHIVE_PASSWORD,
# and for the alert: MAIL_MAILER=smtp, MAIL_HOST, MAIL_PORT, MAIL_USERNAME, MAIL_PASSWORD, MAIL_SCHEME,
# MAIL_FROM_ADDRESS, BACKUP_NOTIFY_EMAIL. Objects are written under BACKUP_S3_ROOT=drill-<run>/ only.
# Isolation: its own throwaway postgres:18 container (label-checked teardown, no DROP); synthetic data only.
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
IMG="${IMG:?}"; ENV_FILE="${ENV_FILE:?}"; OUT="${1:-$(mktemp -d)/result.json}"; HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(stat -c %a "$ENV_FILE")" = 600 ] || { echo "REFUSED: $ENV_FILE must be mode 600" >&2; exit 2; }
RUN="pneur2-$(openssl rand -hex 4)"; PG="$RUN-db"; SPW=$(openssl rand -hex 16)
DBP=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
W="$(mktemp -d)"; chmod 700 "$W"; cp /root/.ccr/ca-bundle.crt "$W/ca.crt" 2>/dev/null || true; chmod 644 "$W/ca.crt" 2>/dev/null || true
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
owned() { [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$1" 2>/dev/null)" = "$RUN" ]; }
teardown() { set +e; owned "$PG" && docker rm -f "$PG" >/dev/null 2>&1; docker volume ls -q --filter "label=nexus.disposable=$RUN" | xargs -r docker volume rm >/dev/null 2>&1; rm -rf "$W"; }
trap teardown EXIT
docker run -d --name "$PG" --label "nexus.disposable=$RUN" -p "127.0.0.1:$DBP:5432" -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=drill postgres:18 >/dev/null
owned "$PG" || exit 1; for i in $(seq 60); do docker exec "$PG" pg_isready -U postgres -d drill >/dev/null 2>&1 && break; sleep 1; done; sleep 2
docker volume create --label "nexus.disposable=$RUN" "$RUN-s" >/dev/null; docker volume create --label "nexus.disposable=$RUN" "$RUN-r" >/dev/null
run() { docker run --rm --network host --add-host pneu-rc-db:127.0.0.1 --env-file "$ENV_FILE" -e BACKUP_S3_ROOT="drill-$RUN" -e BACKUP_DISK=backups -e APP_ENV=production -e APP_DEBUG=false -e APP_KEY="base64:$(openssl rand -base64 32)" -e LOG_CHANNEL=stderr -e DB_CONNECTION=pgsql -e DB_HOST=pneu-rc-db -e DB_PORT=$DBP -e DB_DATABASE=drill -e DB_USERNAME=postgres -e DB_PASSWORD="$SPW" -e SESSION_DRIVER=database -e QUEUE_CONNECTION=database -e CACHE_STORE=database -e RUN_SCHEDULER=false -e OWNER_NAME=TEST -e OWNER_EMAIL=owner.r2@example.test -e "OWNER_PASSWORD=R2-$(openssl rand -hex 10)-Aa9!" -e HTTPS_PROXY -e HTTP_PROXY -e NO_PROXY=127.0.0.1,localhost,pneu-rc-db "$@"; }
SH() { run -v "$RUN-s:/app/storage/app" -v "$RUN-r:/restore" -v "$W/ca.crt:/drill-ca.crt:ro" -v "$HERE/../../2026-11-20/pneu:/acceptance:ro" --entrypoint sh "$IMG" -c "[ -s /drill-ca.crt ] && cp /drill-ca.crt /usr/local/share/ca-certificates/drill.crt && update-ca-certificates >/dev/null 2>&1; $1"; }
SH "php artisan migrate --force >/dev/null && php artisan db:seed --force >/dev/null && php artisan app:create-owner --from-env >/dev/null && php /acceptance/populate.php >/dev/null" >/dev/null 2>&1
FP() { for t in $(docker exec "$PG" psql -U postgres -d "$1" -tAc "select table_name from information_schema.tables where table_schema='public' and table_name not in ('cache','cache_locks','sessions','jobs','job_batches','failed_jobs','notifications') order by 1"); do echo "$t $(docker exec "$PG" psql -U postgres -d "$1" -tAc "select count(*)||':'||md5(coalesce(string_agg(x::text,'|' order by x::text),'')) from public.\"$t\" x")"; done; }
FP drill > "$W/src.txt"
B=0; SH "php artisan backup:run --disable-notifications >/dev/null 2>&1" || B=$?; check "encrypted backup written to the client R2 bucket" "$B" "0"
R=0; SH "php artisan app:backup-restore --disk=backups --into=drill_restored --files-to=/restore/public --documents-to=/restore/documents --force >/dev/null 2>&1" || R=$?; check "restored FROM R2 into a new database" "$R" "0"
FP drill_restored > "$W/dst.txt"; check "every table identical after the R2 round trip" "$(diff -q "$W/src.txt" "$W/dst.txt" >/dev/null && echo identical || echo different)" "identical"
check "tables compared" "$( [ "$(wc -l < "$W/src.txt")" -gt 50 ] && echo many || echo few)" "many"
F=0; run -e BACKUP_S3_SECRET=wrong-secret-for-failure-test -v "$RUN-s:/app/storage/app" -v "$W/ca.crt:/drill-ca.crt:ro" --entrypoint sh "$IMG" -c "[ -s /drill-ca.crt ] && cp /drill-ca.crt /usr/local/share/ca-certificates/drill.crt && update-ca-certificates >/dev/null 2>&1; php artisan backup:run --only-db >/dev/null 2>&1" || F=$?
check "forced R2 failure exits non-zero (the e-mail is sent through the real SMTP to BACKUP_NOTIFY_EMAIL)" "$([ "$F" -ne 0 ] && echo failed || echo succeeded)" "failed"
echo "MANUAL CHECK: confirm the 'Échec de la sauvegarde' e-mail arrived in the BACKUP_NOTIFY_EMAIL inbox, then record it."
python3 - "$OUT" "$FAILED" "$IMG" "${ASSERTS[@]}" <<'PY'
import json,sys
out,failed,img,*a=sys.argv[1:]
json.dump({"rehearsal":"pneu-client-r2-smtp","image":img,"ok":failed=="0","manual":"e-mail receipt confirmed by a person","assertions":[json.loads(x) for x in a]},open(out,"w"),indent=1)
PY
[ $FAILED = 0 ]
