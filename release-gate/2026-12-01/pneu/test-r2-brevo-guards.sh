#!/usr/bin/env bash
# Negative tests of r2-roundtrip-brevo.sh's safety guards (NEXUS #25, 2026-12-01), synthetic values only.
# Usage: IMG=<image> EXPECTED_SHA=<40 hex> ./test-r2-brevo-guards.sh [result.json]
# Each ENV_FILE case is a VALID-shaped live configuration with exactly ONE defect, so a refusal can only come
# from the guard under test. Tripwires: the proxy variables are removed for every case (no route to any
# provider even if a guard failed), and after every case no drill container may exist.
# Also: mock readiness fail-closed (port 443 taken), and the database guards run directly against the image
# (injected DB_URL, redirected host, port mismatch, a second PostgreSQL server with another identity).
set -Eeuo pipefail
IMG="${IMG:?}"; EXPECTED_SHA="${EXPECTED_SHA:?}"; HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:-$(mktemp -d)/guards.json}"
S="$HERE/r2-roundtrip-brevo.sh"; W="$(mktemp -d)"; chmod 700 "$W"; umask 077
ASSERTS=(); FAILED=0; RUN="guards-$(openssl rand -hex 3)"
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
cleanup() { set +e; for c in $(docker ps -aq --filter "label=nexus.disposable=$RUN"); do docker rm -f "$c" >/dev/null; done; [ -n "${HOLD:-}" ] && kill "$HOLD" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
drill_containers() { docker ps -a --format '{{.Names}}' | grep -c '^pneubrevo-' || true; }
BASE=$'BACKUP_S3_ENDPOINT=https://0123456789abcdef0123456789abcdef.r2.cloudflarestorage.com\nBACKUP_S3_REGION=auto\nBACKUP_S3_BUCKET=mouhim-client-backups\nBACKUP_S3_KEY=synthetic-access-key-0001\nBACKUP_S3_SECRET=synthetic-secret-value-0001\nBACKUP_S3_PATH_STYLE=true\nBACKUP_ARCHIVE_PASSWORD=synthetic-archive-password-0001\nMAIL_MAILER=brevo\nBREVO_API_KEY=synthetic-brevo-key-0001\nMAIL_FROM_ADDRESS=alertes@pneu-mouhim.ma\nMAIL_FROM_NAME=PNEU MOUHIM\nBACKUP_NOTIFY_EMAIL=alertes@pneu-mouhim.ma'
live() { # live <env-file> [extra env assignments...] -> "exit|stderr"
  local f="$1"; shift; local rc=0
  env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy -u ALL_PROXY -u all_proxy LIVE_EXPECTED_RECIPIENT=alertes@pneu-mouhim.ma "$@" MODE=live IMG="$IMG" EXPECTED_SHA="$EXPECTED_SHA" ENV_FILE="$f" \
    bash "$S" "$W/ignored.json" > "$W/case.out" 2>&1 || rc=$?
  echo "$rc"; }
case_env() { # case_env <name> <python transform of the BASE lines> -> path (mode 600)
  local p="$W/$1.env"; python3 -c "import sys; lines=sys.argv[1].split('\n'); $2; open(sys.argv[2],'w').write('\n'.join(lines)+'\n')" "$BASE" "$p"; chmod 600 "$p"; echo "$p"; }
expect_refusal() { # name env-file expected-text
  local rc; rc="$(live "$2" LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL)"
  check "$1" "$rc/$(grep -cF -- "$3" "$W/case.out")/$(grep -cE 'synthetic-(secret|brevo|archive|access)|203\.0\.113' "$W/case.out")/$(drill_containers)" "2/1/0/0"; }

# ---- A. Authorization, file mode, image (re-checked: the script changed) ----------------------------------
OK="$(case_env ok 'pass')"
check "no owner authorization phrase: refused" "$(live "$OK")/$(grep -c 'LIVE_AUTHORIZATION' "$W/case.out")/$(drill_containers)" "2/1/0"
chmod 644 "$OK"; check "ENV_FILE readable by others (644): refused" "$(live "$OK" LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL)/$(grep -c 'must be mode 600' "$W/case.out")/$(drill_containers)" "2/1/0"; chmod 600 "$OK"
rc=0; env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy MODE=live LIVE_EXPECTED_RECIPIENT=alertes@pneu-mouhim.ma LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL IMG=local/pneu-rc:5dae30e EXPECTED_SHA="$EXPECTED_SHA" ENV_FILE="$OK" bash "$S" "$W/x.json" > "$W/case.out" 2>&1 || rc=$?
check "image of another commit: refused" "$rc/$(grep -c 'not the expected commit' "$W/case.out")/$(drill_containers)" "2/1/0"

# ---- B. Exact allowlist: one defect per case ----------------------------------------------------------------
expect_refusal "unknown variable DB_URL (synthetic) in ENV_FILE: refused"      "$(case_env dburl "lines.append('DB_URL=postgresql://synthetic:synthetic@203.0.113.10:5432/not_the_drill')")" "DB_URL is not allowed"
expect_refusal "unknown variable DB_HOST in ENV_FILE: refused"                 "$(case_env dbhost "lines.append('DB_HOST=203.0.113.10')")" "DB_HOST is not allowed"
expect_refusal "proxy variable in ENV_FILE: refused"                           "$(case_env proxy "lines.append('HTTPS_PROXY=http://203.0.113.10:3128')")" "HTTPS_PROXY is not allowed"
expect_refusal "SMTP variable in ENV_FILE: refused"                            "$(case_env smtp "lines.append('MAIL_HOST=smtp.example.invalid')")" "MAIL_HOST is not allowed"
expect_refusal "BACKUP_S3_ROOT in ENV_FILE: refused (the drill sets its prefix)" "$(case_env root "lines.append('BACKUP_S3_ROOT=existing-client-data/')")" "BACKUP_S3_ROOT is not allowed"
expect_refusal "unknown arbitrary variable: refused"                           "$(case_env unknown "lines.append('FOO_BAR=1')")" "FOO_BAR is not allowed"
expect_refusal "duplicated variable: refused"                                  "$(case_env dup "lines.append('BREVO_API_KEY=synthetic-brevo-key-0002')")" "BREVO_API_KEY is duplicated"
expect_refusal "bare NAME line (would inherit the caller's value): refused"    "$(case_env bare "lines.append('MAIL_FROM_NAME_EXTRA')")" "malformed"
expect_refusal "export line: refused"                                          "$(case_env export "lines[1]='export '+lines[1]")" "malformed"
expect_refusal "leading space before the name: refused"                        "$(case_env lead "lines[1]=' '+lines[1]")" "malformed"
expect_refusal "lower-case name: refused"                                      "$(case_env lower "lines.append('db_url=postgresql://synthetic@203.0.113.10/x')")" "malformed"
expect_refusal "quoted value: refused"                                         "$(case_env quoted "lines[10]='MAIL_FROM_NAME=\"PNEU MOUHIM\"'")" "remove the quotes"
expect_refusal "value with a trailing space: refused"                          "$(case_env trail "lines[1]=lines[1]+' '")" "leading or trailing spaces"
expect_refusal "missing required variable: refused"                            "$(case_env missing "del lines[8]")" "BREVO_API_KEY is missing or empty"
expect_refusal "endpoint that is not Cloudflare R2: refused"                   "$(case_env endpoint "lines[0]='BACKUP_S3_ENDPOINT=https://203.0.113.10'")" "not a Cloudflare R2 endpoint"
expect_refusal "another bucket than the dedicated client bucket: refused"      "$(case_env bucket "lines[2]='BACKUP_S3_BUCKET=mouhim'")" "not the dedicated client bucket"

# Additional target guards: valid synthetic config, refuse mismatches before any provider call.
check "missing explicit recipient authorization: refused" "$(live "$OK" LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL LIVE_EXPECTED_RECIPIENT=)/$(grep -c 'LIVE_EXPECTED_RECIPIENT must be' "$W/case.out")/$(drill_containers)" "2/1/0"
check "caller cannot override dedicated bucket: refused" "$(live "$OK" LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL BUCKET_EXPECTED=unrelated-bucket)/$(grep -c 'BUCKET_EXPECTED cannot override' "$W/case.out")/$(drill_containers)" "2/1/0"
expect_refusal "mail recipient differs from confirmed mailbox: refused" "$(case_env recipient "lines[11]='BACKUP_NOTIFY_EMAIL=other@example.test'")" "differs from the owner-confirmed recipient"

# ---- C. Mock readiness fails closed (port 443 on loopback already taken) -------------------------------------
python3 -c 'import socket,time;s=socket.socket();s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);s.bind(("127.0.0.1",443));s.listen(8);time.sleep(600)' & HOLD=$!; sleep 1
T0=$SECONDS; rc=0; env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy MODE=mock IMG="$IMG" EXPECTED_SHA="$EXPECTED_SHA" MOTO_SERVER="${MOTO_SERVER:?}" MOTO_PYTHON="${MOTO_PYTHON:?}" bash "$S" "$W/x.json" > "$W/case.out" 2>&1 || rc=$?
kill "$HOLD" 2>/dev/null || true; wait "$HOLD" 2>/dev/null || true; HOLD=""
check "mock not ready (port 443 held by a listener that never answers): refused, bounded, before any database or test" "$rc/$(grep -c 'mock Brevo is not ready' "$W/case.out")/$(grep -c '^PASS  mock 401' "$W/case.out")/$(drill_containers)/$( [ $((SECONDS-T0)) -lt 180 ] && echo bounded || echo slow)" "2/1/0/0/bounded"

# ---- D. Database guards, directly against the image (synthetic addresses; TEST-NET 203.0.113.0/24) -----------
PW="$(openssl rand -hex 12)"; PA="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')"; PB="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')"
for x in "A $PA" "B $PB"; do set -- $x; docker run -d --name "$RUN-$1" --label "nexus.disposable=$RUN" -p "127.0.0.1:$2:5432" -e POSTGRES_PASSWORD="$PW" -e POSTGRES_DB=drill postgres:18 >/dev/null; done
for c in A B; do for i in $(seq 60); do docker exec "$RUN-$c" pg_isready -U postgres -d drill >/dev/null 2>&1 && break; sleep 1; done; done; sleep 2
SYS_A="$(docker exec "$RUN-A" psql -U postgres -tAc 'select system_identifier from pg_control_system()')"
printf 'APP_KEY=base64:%s\nDB_PASSWORD=%s\n' "$(openssl rand -base64 32)" "$PW" > "$W/db.env"
dbguard() { # dbguard <network> <db port> <drill port> <expected sysid> [extra -e ...]
  local net="$1" port="$2" dport="$3" sys="$4"; shift 4; local rc=0
  docker run --rm --network "$net" --add-host pneu-rc-db:127.0.0.1 --env-file "$W/db.env" -e APP_ENV=production -e DB_CONNECTION=pgsql -e DB_HOST=pneu-rc-db \
    -e DB_PORT="$port" -e DRILL_DB_PORT="$dport" -e DB_DATABASE=drill -e DB_USERNAME=postgres -e DB_URL= "$@" -v "$HERE/drill-php:/drill:ro" \
    --entrypoint sh "$IMG" -c "php /drill/db-identity.php $sys" > "$W/db.out" 2>&1 || rc=$?; echo "$rc"; }
check "positive control: the right server is accepted" "$(dbguard host "$PA" "$PA" "$SYS_A")/$(grep -c '"identity_ok":true' "$W/db.out")" "0/1"
check "injected DB_URL (synthetic): refused before any connection (no network)" "$(dbguard none "$PA" "$PA" "$SYS_A" -e DB_URL=postgresql://synthetic:synthetic@203.0.113.10:5432/not_the_drill)/$(grep -c 'DB_URL is set' "$W/db.out")" "2/1"
check "redirected host (synthetic): refused before any connection" "$(dbguard none "$PA" "$PA" "$SYS_A" -e DB_HOST=203.0.113.10)/$(grep -c 'the host is not the drill database' "$W/db.out")" "2/1"
check "port differing from the drill port: refused before any connection" "$(dbguard none "$PB" "$PA" "$SYS_A")/$(grep -c 'the port is not the drill database port' "$W/db.out")" "2/1"
check "another PostgreSQL server behind the same name and port: refused (identity), nothing written" \
  "$(dbguard host "$PB" "$PB" "$SYS_A")/$(grep -c 'different PostgreSQL server' "$W/db.out")/$(docker exec "$RUN-B" psql -U postgres -d drill -tAc "select count(*) from information_schema.tables where table_schema='public'")" "3/1/0"

python3 - "$OUT" "$FAILED" "$IMG" "${ASSERTS[@]}" <<'PY'
import json, sys
out, failed, img, *a = sys.argv[1:]
json.dump({'rehearsal': 'r2-roundtrip-brevo guards (synthetic)', 'image': img, 'ok': failed == '0', 'assertions': [json.loads(x) for x in a]}, open(out, 'w'), indent=1)
print('result:', out, 'ok=%s' % (failed == '0'))
PY
[ "$FAILED" = 0 ]
