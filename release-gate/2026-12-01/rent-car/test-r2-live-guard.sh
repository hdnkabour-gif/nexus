#!/usr/bin/env bash
# Negative tests of r2-live-guard.sh (synthetic values only). Every case runs with GUARD_VALIDATE_ONLY=1, so even
# an unexpected pass could never start the drill or contact R2. Usage: REPO=<rent-car-app at SHA> SHA=<40 hex>
#   IMG_OK=<image labelled SHA> IMG_OTHER=<image not labelled SHA> ./test-r2-live-guard.sh [result.json]
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; G="$HERE/r2-live-guard.sh"; OUT="${1:-$(mktemp -d)/guard.json}"
REPO="${REPO:?}"; SHA="${SHA:?}"; IMG_OK="${IMG_OK:?}"; IMG_OTHER="${IMG_OTHER:?}"
W="$(mktemp -d)"; chmod 700 "$W"; trap 'rm -rf "$W"' EXIT; ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
BASE=$'OFFSITE_S3_ENDPOINT=https://0123456789abcdef0123456789abcdef.r2.cloudflarestorage.com\nOFFSITE_S3_BUCKET=fleetora-client-backups\nOFFSITE_S3_ACCESS_KEY_ID=synthetic-access-key-0001\nOFFSITE_S3_SECRET_ACCESS_KEY=synthetic-secret-value-0001\nOFFSITE_S3_REGION=auto'
mk() { local p="$W/$1.env"; python3 -c "import sys; lines=sys.argv[1].split('\n'); $2; open(sys.argv[2],'w').write('\n'.join(lines)+'\n')" "$BASE" "$p"; chmod 600 "$p"; echo "$p"; }
T0="$(date +%s)"
# Containers created since T0 by the drill (prod-pg18 labels its own nexus.disposable=rcpg18-*) or from the test images:
drill_creates() { docker events --since "$T0" --until "$(date +%s)" --filter event=create --format '{{.Actor.Attributes.image}} {{index .Actor.Attributes "nexus.disposable"}}' \
  | grep -cE "^($IMG_OK|$IMG_OTHER) |rcpg18-" || true; }
leftover_env() { find /tmp -maxdepth 2 -name r2.env 2>/dev/null | wc -l; }
run() { # run <env-file> [VAR=value...] -> exit code; output in $W/out
  local f="$1"; shift; local rc=0
  env GUARD_VALIDATE_ONLY=1 LIVE_AUTHORIZATION=RENT-R2-SYNTHETIC-DRILL EXPECTED_SHA="$SHA" IMG="$IMG_OK" REPO="$REPO" R2_ENV_OWNER="$f" "$@" bash "$G" > "$W/out" 2>&1 || rc=$?; echo "$rc"; }
leak() { grep -cE 'synthetic-(secret|access)|203\.0\.113|0123456789abcdef' "$W/out" || true; }
E0="$(leftover_env)"
OK="$(mk ok pass)"
check "positive control (valid synthetic file): accepted, validate-only stops before any run" "$(run "$OK")/$(grep -c 'configuration valid' "$W/out")/$(grep -c 'running prod-pg18' "$W/out")/$(leak)" "0/1/0/0"
check "no owner authorization: refused" "$(run "$OK" LIVE_AUTHORIZATION=)/$(grep -c 'LIVE_AUTHORIZATION' "$W/out")" "2/1"
chmod 644 "$OK"; check "file readable by others (644): refused" "$(run "$OK")/$(grep -c 'must be mode 600' "$W/out")" "2/1"; chmod 600 "$OK"
check "image not labelled with the expected commit: refused" "$(run "$OK" IMG="$IMG_OTHER")/$(grep -c 'not labelled with EXPECTED_SHA' "$W/out")" "2/1"
check "REPO at another commit: refused" "$(run "$OK" REPO="$HERE")/$(grep -c 'REPO is not checked out' "$W/out")" "2/1"
expect() { check "$1" "$(run "$2")/$(grep -cF -- "$3" "$W/out")/$(leak)" "2/1/0"; }
expect "MIGRATION_DATABASE_URL added: refused"           "$(mk mig "lines.append('MIGRATION_DATABASE_URL=postgres://synthetic@203.0.113.10/x')")" "MIGRATION_DATABASE_URL is not allowed"
expect "NODE_TLS_REJECT_UNAUTHORIZED added: refused"     "$(mk tls "lines.append('NODE_TLS_REJECT_UNAUTHORIZED=0')")" "NODE_TLS_REJECT_UNAUTHORIZED is not allowed"
expect "proxy variable added: refused"                   "$(mk proxy "lines.append('HTTPS_PROXY=http://203.0.113.10:3128')")" "HTTPS_PROXY is not allowed"
expect "DATABASE_URL added: refused"                     "$(mk db "lines.append('DATABASE_URL=postgres://synthetic@203.0.113.10/x')")" "DATABASE_URL is not allowed"
expect "duplicated variable: refused"                    "$(mk dup "lines.append('OFFSITE_S3_SECRET_ACCESS_KEY=synthetic-secret-value-0002')")" "is duplicated"
expect "bare NAME line (inherits the caller's value): refused" "$(mk bare "lines.append('OFFSITE_S3_PREFIX')")" "malformed"
expect "export line: refused"                            "$(mk export "lines[0]='export '+lines[0]")" "malformed"
expect "quoted value: refused"                           "$(mk quoted "lines[4]='OFFSITE_S3_REGION=\"auto\"'")" "no quotes or surrounding spaces"
expect "the other application's bucket: refused"         "$(mk bucket "lines[1]='OFFSITE_S3_BUCKET=mouhim-client-backups'")" "not the dedicated client bucket"
expect "region other than auto: refused"                 "$(mk region "lines[4]='OFFSITE_S3_REGION=us-east-1'")" "must be auto"
expect "endpoint that is not Cloudflare R2: refused"     "$(mk ep "lines[0]='OFFSITE_S3_ENDPOINT=https://203.0.113.10'")" "not a Cloudflare R2 endpoint"
expect "missing variable: refused"                       "$(mk missing "del lines[2]")" "OFFSITE_S3_ACCESS_KEY_ID is missing"
check "no drill container was created by any case" "$(drill_creates)" "0"
check "no sanitized secret file left in /tmp" "$(leftover_env)" "$E0"
python3 - "$OUT" "$FAILED" "${ASSERTS[@]}" <<'PY'
import json, sys
out, failed, *a = sys.argv[1:]
json.dump({'rehearsal': 'rent-car r2-live-guard (synthetic, validate-only)', 'sha': __import__('os').environ.get('SHA'), 'ok': failed == '0', 'assertions': [json.loads(x) for x in a]}, open(out, 'w'), indent=1)
print('result:', out, 'ok=%s' % (failed == '0'))
PY
[ "$FAILED" = 0 ]
