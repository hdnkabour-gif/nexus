#!/usr/bin/env bash
# PNEU CLIENT R2 round trip + backup-failure alert over Brevo HTTPS (fail-closed). NEXUS #25, 2026-12-01.
# Successor of 2026-11-30/pneu/r2-roundtrip-smtp.sh, which is HISTORICAL and must NOT be run on Hobby.
# Follows RAILWAY-CLIENT-CHANGES-AND-RUN-ORDER.md (revised 2026-11-30), section 4.
#
#   MODE=mock IMG=<image> EXPECTED_SHA=<40 hex> MOTO_SERVER=<moto_server> MOTO_PYTHON=<python with boto3> \
#     ./r2-roundtrip-brevo.sh [result.json]
#       Validation of the machinery WITHOUT any provider: S3 = local moto, Brevo = local mock over HTTPS
#       (test CA generated here, api.brevo.com pinned to 127.0.0.1). Not a proof of R2 or Brevo.
#   MODE=live IMG=<image> EXPECTED_SHA=<40 hex> ENV_FILE=<mode 0600 file> \
#     LIVE_EXPECTED_RECIPIENT=<owner-confirmed mailbox> LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL \
#     ./r2-roundtrip-brevo.sh [result.json]
#       OWNER ONLY, after explicit authorization, on the owner's machine: writes ONE encrypted synthetic
#       archive under drill-<run>/ in the client bucket (nothing else is touched), restores it into a new
#       throwaway database, and sends exactly ONE real e-mail: the backup-failure alert, through Brevo,
#       to BACKUP_NOTIFY_EMAIL, with a unique token in its subject. The negative mail paths (invalid key,
#       quota, timeout) always use the local mock, so they never send real e-mail. Forced backup
#       failures point the backup at a closed local port: they never call R2.
#
# ENV_FILE (live; mode 0600; never printed, never committed): EXACTLY these 12 lines NAME=value, nothing else:
#   BACKUP_S3_ENDPOINT BACKUP_S3_REGION BACKUP_S3_BUCKET BACKUP_S3_KEY BACKUP_S3_SECRET BACKUP_S3_PATH_STYLE
#   BACKUP_ARCHIVE_PASSWORD MAIL_MAILER=brevo BREVO_API_KEY MAIL_FROM_ADDRESS MAIL_FROM_NAME BACKUP_NOTIFY_EMAIL.
#   Refused (names and line numbers reported, never values): any other name (DB_*, proxies, SMTP, BACKUP_S3_ROOT…),
#   duplicates, malformed lines (export, leading space, bare NAME that would inherit the caller's value),
#   quotes, surrounding spaces, control characters. Docker only receives a sanitized copy of the 12 values.
# Database isolation: DB_URL is forced empty and refused if set; every container run first proves its resolved
#   connection reaches this run's disposable PostgreSQL (cluster system_identifier) before migrate/seed/write.
# Network isolation: setup, mock and forced-failure runs see no proxy variable (no_proxy=*); only live R2/Brevo
#   runs get the caller's proxy variables, by name, with 127.0.0.1/localhost/pneu-rc-db always bypassing them.
#   The mock binds 127.0.0.1:443 only; if it is not ready (port taken, start failure) nothing runs.
# Result: machine assertions and the human receipt are separate. In live mode the overall status stays
# BLOCKED_PENDING_RECEIPT until a person confirms the e-mail with the printed token arrived.
# Not claimed: Docker hands environment values to the containers; a privileged operator of this machine
# can read them. Isolation: throwaway postgres:18 and volumes (label-checked teardown), synthetic data.
set -Eeuo pipefail
trap 'echo "FATAL: line ${LINENO}: ${BASH_COMMAND}" >&2' ERR
MODE="${MODE:?MODE=mock|live}"; IMG="${IMG:?}"; EXPECTED_SHA="${EXPECTED_SHA:?}"
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:-$(mktemp -d)/result.json}"
refuse() { echo "REFUSED: $*" >&2; exit 2; }
# Never allow a caller to redirect this rehearsal to a different bucket.
[ "${BUCKET_EXPECTED:-mouhim-client-backups}" = mouhim-client-backups ] || refuse "BUCKET_EXPECTED cannot override the dedicated client bucket"
BUCKET_EXPECTED=mouhim-client-backups
case "$MODE" in mock|live) ;; *) refuse "MODE must be mock or live";; esac
[[ "$EXPECTED_SHA" =~ ^[0-9a-f]{40}$ ]] || refuse "EXPECTED_SHA must be a full 40-hex commit"
if [ "$MODE" = live ]; then
  [ "${LIVE_AUTHORIZATION:-}" = R2-UPLOAD-AND-ONE-ALERT-EMAIL ] || refuse "live mode needs LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL (owner authorization)"
  [ -n "${LIVE_EXPECTED_RECIPIENT:-}" ] || refuse "LIVE_EXPECTED_RECIPIENT must be the owner-confirmed mailbox"
  [ -f "${ENV_FILE:-}" ] || refuse "ENV_FILE is required in live mode"
  [ "$(stat -c %a "$ENV_FILE")" = 600 ] || refuse "$ENV_FILE must be mode 600"
else
  [ -x "${MOTO_SERVER:-}" ] && [ -x "${MOTO_PYTHON:-}" ] || refuse "mock mode needs MOTO_SERVER and MOTO_PYTHON"
fi
command -v docker >/dev/null && command -v openssl >/dev/null && command -v python3 >/dev/null || refuse "docker, openssl and python3 are required"

RUN="pneubrevo-$(openssl rand -hex 4)"; PREFIX="drill-$RUN"; TOKEN="PNEU-DRILL-$(openssl rand -hex 5 | tr 'a-f' 'A-F')"
PG="$RUN-db"; MOCKC="$RUN-brevo"; W="$(mktemp -d)"; chmod 700 "$W"; umask 077
ASSERTS=(); FAILED=0; MOTO_PID=""
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
gate() { [ "$FAILED" = 0 ] || refuse "precondition failed before $1; no further operation"; }
owned() { [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$1" 2>/dev/null)" = "$RUN" ]; }
teardown() { set +e; for c in "$PG" "$MOCKC"; do owned "$c" && docker rm -f "$c" >/dev/null 2>&1; done
  docker volume ls -q --filter "label=nexus.disposable=$RUN" | xargs -r docker volume rm >/dev/null 2>&1
  [ -n "$MOTO_PID" ] && kill "$MOTO_PID" 2>/dev/null; rm -rf "$W"; }
trap teardown EXIT
# J <file> <expr>: evaluates <expr> on the LAST line of <file> that is a JSON object (log lines may surround it).
J() { python3 -c '
import json,sys
d=None
for line in reversed(open(sys.argv[1], errors="replace").read().splitlines()):
    try:
        d=json.loads(line)
        if isinstance(d,dict): break
    except ValueError: pass
    d=None
if d is None: print("NO-JSON"); sys.exit(0)
try: v=eval(sys.argv[2],{"d":d})
except Exception as e: v="ERROR:"+type(e).__name__
print(json.dumps(v) if isinstance(v,(dict,list)) else v)' "$1" "$2"; }
freeport() { python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])'; }

# ---- 1. Pinned image ---------------------------------------------------------------------------------
check "image revision label = expected commit" "$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMG")" "$EXPECTED_SHA"
check "image /app/REVISION = expected commit" "$(docker run --rm --entrypoint cat "$IMG" /app/REVISION)" "$EXPECTED_SHA"
[ "$FAILED" = 0 ] || refuse "the image is not the expected commit"

# ---- 2. Configuration: exact allowlist; docker only ever sees the sanitized copy written here --------
OWNERF="$W/owner.env"; ENVF="$W/drill.env"
if [ "$MODE" = live ]; then cp "$ENV_FILE" "$OWNERF"; else
  S3P="$(freeport)"; "$MOTO_SERVER" -H 127.0.0.1 -p "$S3P" > "$W/moto.log" 2>&1 & MOTO_PID=$!; sleep 3
  "$MOTO_PYTHON" -c "import boto3;c=boto3.client('s3',endpoint_url='http://127.0.0.1:$S3P',aws_access_key_id='mock',aws_secret_access_key='mock',region_name='us-east-1');c.create_bucket(Bucket='$BUCKET_EXPECTED');c.put_object(Bucket='$BUCKET_EXPECTED',Key='existing/keep-this-object.txt',Body=b'pre-existing object, must stay untouched')"
  printf '%s\n' "BACKUP_S3_ENDPOINT=http://127.0.0.1:$S3P" BACKUP_S3_REGION=us-east-1 "BACKUP_S3_BUCKET=$BUCKET_EXPECTED" BACKUP_S3_KEY=mock-access-key \
    BACKUP_S3_SECRET=mock-secret-key BACKUP_S3_PATH_STYLE=true "BACKUP_ARCHIVE_PASSWORD=$(openssl rand -hex 20)" MAIL_MAILER=brevo BREVO_API_KEY=mock-ok \
    MAIL_FROM_ADDRESS=alertes@pneu-mouhim.ma "MAIL_FROM_NAME=PNEU MOUHIM" BACKUP_NOTIFY_EMAIL=alertes@pneu-mouhim.ma > "$OWNERF"
fi
python3 - "$OWNERF" "$ENVF" "$MODE" "$BUCKET_EXPECTED" > "$W/config.out" <<'PY2' || { cat "$W/config.out" >&2; refuse "configuration (names and line numbers above; no value printed)"; }
import os, re, sys
src, dst, mode, bucket = sys.argv[1:]
ALLOWED = ['BACKUP_S3_ENDPOINT', 'BACKUP_S3_REGION', 'BACKUP_S3_BUCKET', 'BACKUP_S3_KEY', 'BACKUP_S3_SECRET', 'BACKUP_S3_PATH_STYLE',
           'BACKUP_ARCHIVE_PASSWORD', 'MAIL_MAILER', 'BREVO_API_KEY', 'MAIL_FROM_ADDRESS', 'MAIL_FROM_NAME', 'BACKUP_NOTIFY_EMAIL']
errors, env = [], {}
try:
    text = open(src, encoding='utf-8').read()
except UnicodeDecodeError:
    print('the file is not UTF-8 text'); sys.exit(1)
for n, line in enumerate(text.split('\n'), 1):
    line = line[:-1] if line.endswith('\r') else line
    if line == '' or line.startswith('#'): continue
    m = re.fullmatch(r'([A-Z][A-Z0-9_]*)=(.*)', line)
    if not m:
        errors.append(f'line {n}: malformed: expected NAME=value with an upper-case NAME at the start of the line '
                      '(no "export", no leading space, no bare NAME, which would inherit a value from the caller)'); continue
    k, v = m.groups()
    if k not in ALLOWED: errors.append(f'line {n}: {k} is not allowed (exact list only; DB_*, proxies, SMTP and BACKUP_S3_ROOT are refused)'); continue
    if k in env: errors.append(f'line {n}: {k} is duplicated'); continue
    if v != v.strip(): errors.append(f'line {n}: {k} has leading or trailing spaces')
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'': errors.append(f'line {n}: {k}: remove the quotes (docker --env-file passes them literally)')
    if any(ord(c) < 32 for c in v): errors.append(f'line {n}: {k} contains a control character')
    env[k] = v
for k in ALLOWED:
    if not env.get(k): errors.append(f'{k} is missing or empty')
if env.get('MAIL_MAILER') != 'brevo': errors.append('MAIL_MAILER must be brevo')
if mode == 'live' and env.get('BACKUP_NOTIFY_EMAIL') != os.environ.get('LIVE_EXPECTED_RECIPIENT'):
    errors.append('BACKUP_NOTIFY_EMAIL differs from the owner-confirmed recipient')
if env.get('BACKUP_S3_BUCKET') != bucket: errors.append(f'BACKUP_S3_BUCKET is not the dedicated client bucket ({bucket})')
if env.get('BACKUP_S3_PATH_STYLE') not in ('true', 'false'): errors.append('BACKUP_S3_PATH_STYLE must be true or false')
if mode == 'live' and not re.fullmatch(r'https://[0-9a-f]{32}(\.eu)?\.r2\.cloudflarestorage\.com/?', env.get('BACKUP_S3_ENDPOINT', '')):
    errors.append('BACKUP_S3_ENDPOINT is not a Cloudflare R2 endpoint')
if mode == 'live' and env.get('BREVO_API_KEY', '').startswith('mock-'): errors.append('BREVO_API_KEY is a mock value')
for k in ['MAIL_FROM_ADDRESS', 'BACKUP_NOTIFY_EMAIL']:
    if not re.fullmatch(r'[^@\s]+@[^@\s]+\.[^@\s]+', env.get(k, '')): errors.append(f'{k} is not an e-mail address')
if len(env.get('BACKUP_ARCHIVE_PASSWORD', '')) < 16: errors.append('BACKUP_ARCHIVE_PASSWORD is shorter than 16 characters')
if errors: print('\n'.join(errors)); sys.exit(1)
fd = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, 'w') as f: f.write(''.join(f'{k}={env[k]}\n' for k in ALLOWED))
print('configuration OK')
PY2
rm -f "$OWNERF"
check "configuration: exact allowlist, no unknown/duplicate/malformed/bare line (no value printed)" "$(tail -1 "$W/config.out")" "configuration OK"
check "docker receives only the 12 allowed variables (sanitized copy)" "$(cut -d= -f1 "$ENVF" | sort | tr '\n' ' ')" "BACKUP_ARCHIVE_PASSWORD BACKUP_NOTIFY_EMAIL BACKUP_S3_BUCKET BACKUP_S3_ENDPOINT BACKUP_S3_KEY BACKUP_S3_PATH_STYLE BACKUP_S3_REGION BACKUP_S3_SECRET BREVO_API_KEY MAIL_FROM_ADDRESS MAIL_FROM_NAME MAIL_MAILER "
SECRETS_FILE="$W/secret-values"; python3 - "$ENVF" > "$SECRETS_FILE" <<'PY2'
import sys
for line in open(sys.argv[1]):
    k, _, v = line.rstrip('\n').partition('=')
    if k in ('BACKUP_S3_KEY', 'BACKUP_S3_SECRET', 'BACKUP_ARCHIVE_PASSWORD', 'BREVO_API_KEY') and len(v) >= 8: print(v)
PY2
# Synthetic run-only secrets, in a file (never on a command line).
SPW="$(openssl rand -hex 16)"; printf '%s\n' "APP_KEY=base64:$(openssl rand -base64 32)" "DB_PASSWORD=$SPW" "OWNER_PASSWORD=Dr-$(openssl rand -hex 10)-Aa9!" > "$W/run.env"

# ---- 3. Mock Brevo (negative paths in every mode; the positive path in mock mode) --------------------
mkdir -p "$W/mock"; chmod 755 "$W/mock"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=$RUN mock CA" -keyout "$W/mock/ca.key" -out "$W/mock/ca.crt" -addext basicConstraints=critical,CA:TRUE >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -subj "/CN=api.brevo.com" -keyout "$W/mock/mock.key" -out "$W/mock/mock.csr" >/dev/null 2>&1
printf 'subjectAltName=DNS:api.brevo.com\n' > "$W/mock/ext.cnf"
openssl x509 -req -in "$W/mock/mock.csr" -CA "$W/mock/ca.crt" -CAkey "$W/mock/ca.key" -CAcreateserial -days 1 -extfile "$W/mock/ext.cnf" -out "$W/mock/mock.crt" >/dev/null 2>&1
rm -f "$W/mock/ca.key"; chmod 644 "$W/mock/"*; touch "$W/mock/requests.jsonl"; chmod 666 "$W/mock/requests.jsonl"
cp "$HERE/mock-brevo.cjs" "$W/mock/mock-brevo.cjs"
docker run -d --name "$MOCKC" --label "nexus.disposable=$RUN" --network host -v "$W/mock:/m" --entrypoint node node:22-bookworm-slim /m/mock-brevo.cjs /m 443 >/dev/null
cp "$HERE/mock-probe.cjs" "$W/mock/mock-probe.cjs"
# Bounded probe from a host-network container (same namespace as the mock and the app runs): fails closed.
READY=0; for i in $(seq 15); do
  docker run --rm --network host --add-host api.brevo.com:127.0.0.1 -v "$W/mock:/m:ro" --entrypoint node node:22-bookworm-slim /m/mock-probe.cjs > "$W/probe.json" 2>/dev/null || true
  if [ "$(J "$W/probe.json" 'd["ready"]')" = True ]; then READY=1; break; fi; sleep 1; done
[ "$READY" = 1 ] && [ "$(docker inspect -f '{{.State.Running}}' "$MOCKC" 2>/dev/null)" = true ] \
  || refuse "the mock Brevo is not ready on 127.0.0.1:443 (port in use or start failure): nothing was run"
# 0100007F = 127.0.0.1 in /proc/net/tcp: exactly one listener on :443, the loopback (never 0.0.0.0 or ::).
[ "$(J "$W/probe.json" '",".join(sorted(d["listen"]))')" = 0100007F ] || refuse "port 443 is not bound to loopback only: nothing was run"
check "mock Brevo ready and bound to 127.0.0.1:443 only" "ready" "ready"
: > "$W/mock/requests.jsonl"   # the readiness probe above is not a mail request

# ---- 4. Disposable database, volumes, synthetic books and files ---------------------------------------
DBP="$(freeport)"
docker run -d --name "$PG" --label "nexus.disposable=$RUN" -p "127.0.0.1:$DBP:5432" -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD="$SPW" -e POSTGRES_DB=drill postgres:18 >/dev/null
owned "$PG" || refuse "database container not owned by this run"
for i in $(seq 60); do docker exec "$PG" pg_isready -U postgres -d drill >/dev/null 2>&1 && break; sleep 1; done; sleep 2
SYSID="$(docker exec "$PG" psql -U postgres -tAc 'select system_identifier from pg_control_system()')"
[[ "$SYSID" =~ ^[0-9]{10,}$ ]] || refuse "cannot read the drill database identity"
docker volume create --label "nexus.disposable=$RUN" "$RUN-s" >/dev/null; docker volume create --label "nexus.disposable=$RUN" "$RUN-r" >/dev/null
# Proxies: only live --egress runs (R2, Brevo) get the caller's proxy variables, by name, and local
# addresses always bypass them. Every other run (setup, mocks, forced failures) sees no proxy at all.
PROXY=(); if [ "$MODE" = live ]; then for v in HTTPS_PROXY HTTP_PROXY https_proxy http_proxy ALL_PROXY all_proxy; do [ -n "${!v:-}" ] && PROXY+=(-e "$v"); done; fi
LOCAL_BYPASS=127.0.0.1,localhost,::1,pneu-rc-db
# Explicit empty values override Docker client config auto-injection of proxy variables.
CLEAR_PROXY=(-e HTTPS_PROXY= -e HTTP_PROXY= -e https_proxy= -e http_proxy= -e ALL_PROXY= -e all_proxy= -e FTP_PROXY= -e ftp_proxy=)
MOCKNET=(--add-host api.brevo.com:127.0.0.1 -v "$W/mock/ca.crt:/drill-mock-ca.crt:ro")
CA_INSTALL='if [ -s /drill-mock-ca.crt ]; then cp /drill-mock-ca.crt /usr/local/share/ca-certificates/drill-mock-ca.crt && update-ca-certificates >/dev/null 2>&1; fi; '
# app [--egress] [extra docker args...] -- <shell command>
# Every run first proves that its resolved connection reaches THIS drill's PostgreSQL server
# (system_identifier read above from the container), with DB_URL forced empty; only then does it run.
app() { local egress=0 extra=() net=("${CLEAR_PROXY[@]}" -e "no_proxy=*" -e "NO_PROXY=*"); [ "$1" = --egress ] && { egress=1; shift; }
  while [ "$1" != -- ]; do extra+=("$1"); shift; done; shift
  if [ "$egress" = 1 ] && [ "$MODE" = live ]; then net=("${CLEAR_PROXY[@]}" "${PROXY[@]}" -e "no_proxy=$LOCAL_BYPASS" -e "NO_PROXY=$LOCAL_BYPASS"); fi
  docker run --rm --network host --add-host pneu-rc-db:127.0.0.1 --env-file "$ENVF" --env-file "$W/run.env" \
    -e BACKUP_S3_ROOT="$PREFIX" -e BACKUP_DISK=backups -e APP_NAME="$TOKEN" -e APP_ENV=production -e APP_DEBUG=false -e LOG_CHANNEL=stderr -e LOG_LEVEL=warning \
    -e DB_CONNECTION=pgsql -e DB_URL= -e DB_HOST=pneu-rc-db -e DB_PORT="$DBP" -e DRILL_DB_PORT="$DBP" -e DB_DATABASE=drill -e DB_USERNAME=postgres \
    -e SESSION_DRIVER=database -e QUEUE_CONNECTION=database -e CACHE_STORE=database -e RUN_SCHEDULER=false -e OWNER_NAME=TEST -e OWNER_EMAIL=owner.drill@example.test "${net[@]}" \
    -v "$RUN-s:/app/storage/app" -v "$RUN-r:/restore" -v "$HERE/drill-php:/drill:ro" -v "$HERE/../../2026-11-20/pneu:/acceptance:ro" \
    "${extra[@]}" --entrypoint sh "$IMG" -c "${CA_INSTALL}php /drill/db-identity.php $SYSID >/dev/null && $1"; }
# Self-test with synthetic values: a DB_URL injected into the container is refused before any connection
# (no network at all, so a connection error could not pass for a refusal).
INJ=0; docker run --rm --network none --env-file "$W/run.env" -e APP_ENV=production -e DB_CONNECTION=pgsql -e DB_HOST=pneu-rc-db -e DB_PORT="$DBP" \
  -e DRILL_DB_PORT="$DBP" -e DB_DATABASE=drill -e DB_URL=postgresql://synthetic:synthetic@203.0.113.10:5432/not_the_drill -v "$HERE/drill-php:/drill:ro" \
  --entrypoint sh "$IMG" -c "php /drill/db-identity.php $SYSID" > "$W/inject.out" 2>&1 || INJ=$?
check "an injected DB_URL (synthetic) is refused before any connection" "$INJ/$(grep -c 'REFUSED: DB_URL is set' "$W/inject.out")" "2/1"
app -- "php /drill/db-identity.php $SYSID" > "$W/identity.out" 2>&1
check "the resolved connection is the drill's own server (system_identifier), before any write" "$(J "$W/identity.out" 'd["identity_ok"]')" "True"
app "${MOCKNET[@]}" -e BACKUP_S3_ENDPOINT=http://127.0.0.1:9 -- "php /drill/proxy-env.php" > "$W/proxy.out" 2>&1
check "mock and forced-failure runs: no proxy variable visible, no_proxy=*" "$(J "$W/proxy.out" '"%d/%s" % (len(d["proxies_visible"]), d["no_proxy"])')" "0/*"
gate "database initialization"
app -- "php artisan migrate --force >/dev/null && php artisan db:seed --force >/dev/null && php artisan app:create-owner --from-env >/dev/null && php /acceptance/populate.php >/dev/null && php /drill/drill-files.php" > "$W/setup.out" 2>&1
check "synthetic books and files written (secure-receipts exit 0)" "$(J "$W/setup.out" 'd["secure_receipts_exit"]')" "0"

FP() { for t in $(docker exec "$PG" psql -U postgres -d "$1" -tAc "select table_name from information_schema.tables where table_schema='public' and table_name not in ('cache','cache_locks','sessions','jobs','job_batches','failed_jobs','notifications') order by 1"); do echo "$t $(docker exec "$PG" psql -U postgres -d "$1" -tAc "select count(*)||':'||md5(coalesce(string_agg(x::text,'|' order by x::text),'')) from public.\"$t\" x")"; done; }
FP drill > "$W/src.tables"
app -- "php /drill/files-inventory.php source" > "$W/src.files" 2>&1
check "source inventory: >50 tables, >0 rows overall" "$( [ "$(wc -l < "$W/src.tables")" -gt 50 ] && awk '{split($2,a,":"); s+=a[1]} END {print (s>0)?"nonempty":"empty"}' "$W/src.tables" || echo few)" "nonempty"
check "source files: public and private (documents) both non-empty" "$(J "$W/src.files" '"%d/%d" % (len(d["public"])>0, len(d["documents"])>0)')" "1/1"

gate "provider contact"
# ---- 5. Encrypted backup to the client bucket, under drill-<run>/ only ---------------------------------
app --egress -- "php /drill/archive-check.php $PREFIX snapshot" > "$W/outside.json" 2>&1
check "outside-prefix snapshot is valid" "$(J "$W/outside.json" 'bool(d["outside_sha256"] and len(d["outside_sha256"]) == 64 and d["outside_objects"] >= 0)')" "True"
gate "R2 upload"
B=0; app --egress -- "php artisan backup:run --disable-notifications" > "$W/backup.out" 2>&1 || B=$?
check "encrypted backup written to the client bucket (exit 0)" "$B" "0"
app --egress -v "$W:/w:ro" -- "php /drill/archive-check.php $PREFIX check /w/outside.json" > "$W/archive.out" 2>&1 || true
check "exactly one archive under $PREFIX/" "$(J "$W/archive.out" 'd["archives_in_prefix"]')" "1"
check "every archive entry encrypted" "$(J "$W/archive.out" '"%s" % (d["entries"]>0 and d["entries"]==d["encrypted_entries"])')" "True"
check "objects outside the drill prefix untouched" "$(J "$W/archive.out" 'd["outside_unchanged"]')" "True"

# ---- 6. Restore FROM the bucket into a NEW database and folders, then compare ---------------------------
gate "R2 restore"
R=0; app --egress -- "php artisan app:backup-restore --disk=backups --into=drill_restored --files-to=/restore/public --documents-to=/restore/documents --force" > "$W/restore.out" 2>&1 || R=$?
check "restored from the bucket into a new database (exit 0)" "$R" "0"
check "source and restored databases are distinct and both present" "$(docker exec "$PG" psql -U postgres -tAc "select count(*) from pg_database where datname in ('drill','drill_restored')")" "2"
FP drill_restored > "$W/dst.tables"
check "every table identical after the round trip (count + md5)" "$(diff -q "$W/src.tables" "$W/dst.tables" >/dev/null && echo identical || echo different)" "identical"
app -- "php /drill/files-inventory.php restored /restore/public /restore/documents" > "$W/dst.files" 2>&1
check "public and private files identical (SHA-256 per file)" "$(python3 -c 'import json,sys; a=json.loads(open(sys.argv[1]).read().strip().splitlines()[-1]); b=json.loads(open(sys.argv[2]).read().strip().splitlines()[-1]); print(a==b)' "$W/src.files" "$W/dst.files")" "True"

# ---- 7. Mail: static configuration, then the negative paths (always the local mock) ----------------------
app -- "php artisan app:go-live-audit" > "$W/audit.out" 2>&1 || true
check "backup alert e-mail configuration PASS (static; not delivery)" "$(grep -c '^Backup alert e-mail: PASS' "$W/audit.out")" "1"
gate "mail test"
# Prove the local endpoint refuses connections in the same networking namespace.
app -- "php /drill/closed-port.php" || refuse "forced-failure port is not a confirmed closed loopback port"
NOTIF=0; FAILPORT=(-e BACKUP_S3_ENDPOINT=http://127.0.0.1:9)
for case in 401:"authentication or authorization (HTTP 401)" 429:"rate limit or quota (HTTP 429)" timeout:"provider unreachable or timed out"; do
  b="${case%%:*}"; want="${case#*:}"; before="$(wc -l < "$W/mock/requests.jsonl")"
  app "${MOCKNET[@]}" "${FAILPORT[@]}" -e BREVO_API_KEY="mock-$b" -- "php /drill/closed-port.php && php /drill/alert-capture.php" > "$W/neg-$b.out" 2>&1 || true
  check "mock $b: the backup command fails (exit 1)" "$(J "$W/neg-$b.out" 'd["exit"]')" "1"
  check "mock $b: the e-mail failure is named, sanitized" "$(J "$W/neg-$b.out" '"%s" % ("'"$want"'" in (d["mail_error"] or ""))')" "True"
  check "mock $b: exactly one mail request, to one recipient, no e-mail accepted" "$(($(wc -l < "$W/mock/requests.jsonl") - before))/$(tail -1 "$W/mock/requests.jsonl" | python3 -c 'import json,sys; print(json.load(sys.stdin)["to_count"])')/$(J "$W/neg-$b.out" 'len(d["accepted"])')" "1/1/0"
  app -- "php /drill/alert-inapp.php" > "$W/inapp-$b.out" 2>&1; NOTIF=$((NOTIF+1))
  check "mock $b: the owners still get the in-app alert" "$(J "$W/inapp-$b.out" 'd["owner_notifications"]')" "$NOTIF"
done

# ---- 8. The positive alert: mock (mock mode) or ONE real e-mail through Brevo (live mode) ---------------
gate "positive alert (one real email in live mode)"
before="$(wc -l < "$W/mock/requests.jsonl")"; ACCEPTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
if [ "$MODE" = mock ]; then app "${MOCKNET[@]}" "${FAILPORT[@]}" -e BREVO_API_KEY=mock-ok -- "php /drill/closed-port.php && php /drill/alert-capture.php" > "$W/alert.out" 2>&1 || true
else app --egress "${FAILPORT[@]}" -- "php /drill/closed-port.php && php /drill/alert-capture.php" > "$W/alert.out" 2>&1 || true; fi
check "alert: the backup command fails (exit 1)" "$(J "$W/alert.out" 'd["exit"]')" "1"
check "alert: exactly one e-mail accepted by the provider, with a message id" "$(J "$W/alert.out" '"%d/%s" % (len(d["accepted"]), bool(d["accepted"] and d["accepted"][0]["message_id"].strip()))')" "1/True"
check "alert: the subject carries the run token" "$(J "$W/alert.out" '"%s" % (bool(d["accepted"]) and "'"$TOKEN"'" in d["accepted"][0]["subject"])')" "True"
if [ "$MODE" = mock ]; then check "alert (mock): the mock received exactly that request" "$(($(wc -l < "$W/mock/requests.jsonl") - before))/$(tail -1 "$W/mock/requests.jsonl" | python3 -c 'import json,sys; print(json.load(sys.stdin)["behaviour"])')" "1/mock-ok"
else check "alert (live): the local mock received nothing" "$(($(wc -l < "$W/mock/requests.jsonl") - before))" "0"; fi
app -- "php /drill/alert-inapp.php" > "$W/inapp-alert.out" 2>&1; NOTIF=$((NOTIF+1))
check "alert: the owners also get the in-app alert" "$(J "$W/inapp-alert.out" 'd["owner_notifications"]')" "$NOTIF"
MESSAGE_ID="$(J "$W/alert.out" 'd["accepted"][0]["message_id"] if d["accepted"] else ""')"

# ---- 9. No secret value in anything this run captured -----------------------------------------------------
check "no secret value in any captured output" "$(python3 - "$SECRETS_FILE" "$W" <<'PY'
import glob, sys
values = [v.strip() for v in open(sys.argv[1]) if v.strip()]
n = 0
for f in glob.glob(sys.argv[2] + '/*.out') + glob.glob(sys.argv[2] + '/*.json') + [sys.argv[2] + '/mock/requests.jsonl']:
    text = open(f, errors='replace').read()
    n += sum(text.count(v) for v in values if not v.startswith('mock-'))
print(n)
PY
)" "0"

# ---- 10. Result ----------------------------------------------------------------------------------------------
python3 - "$OUT" "$FAILED" "$MODE" "$IMG" "$EXPECTED_SHA" "$PREFIX" "$TOKEN" "$MESSAGE_ID" "$ACCEPTED_AT" "${ASSERTS[@]}" <<'PY'
import json, sys
out, failed, mode, img, sha, prefix, token, mid, at, *a = sys.argv[1:]
machine_ok = failed == '0'
json.dump({'rehearsal': 'pneu-client-r2-brevo', 'mode': mode, 'image': img, 'image_revision': sha, 'drill_prefix': prefix + '/',
    'machine_ok': machine_ok,
    'mail': {'token': token, 'provider_message_id': mid or None, 'accepted_at_utc': at if mid else None,
             'meaning': 'accepted by the provider; NOT proof of delivery'},
    'receipt': 'NOT_APPLICABLE_MOCK' if mode == 'mock' else 'PENDING_OWNER_CONFIRMATION',
    'overall_status': ('MOCK_PASS_NOT_A_PROVIDER_PROOF' if mode == 'mock' else 'BLOCKED_PENDING_RECEIPT') if machine_ok else 'FAIL',
    'left_in_bucket': None if mode == 'mock' else 'one encrypted synthetic archive under ' + prefix + '/ (remove only with the owner)',
    'assertions': [json.loads(x) for x in a]}, open(out, 'w'), indent=1)
print('result:', out, 'machine_ok=%s' % machine_ok)
PY
if [ "$MODE" = live ] && [ "$FAILED" = 0 ]; then
  echo "OWNER: confirm that the e-mail whose subject contains $TOKEN arrived in the BACKUP_NOTIFY_EMAIL mailbox"
  echo "       (provider message id: $MESSAGE_ID). Until then the status is BLOCKED_PENDING_RECEIPT."
fi
[ "$FAILED" = 0 ]
