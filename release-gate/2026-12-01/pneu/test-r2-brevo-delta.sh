#!/usr/bin/env bash
# Targeted validation of the live-provider safety delta (NEXUS PR #36, a2d85be) on the final PNEU RC image,
# synthetic values only, no provider contact. Complements test-r2-brevo-guards.sh (pinned bucket, recipient).
# Usage: IMG=<image> EXPECTED_SHA=<40 hex> MOTO_SERVER=<path> MOTO_PYTHON=<path> ./test-r2-brevo-delta.sh [result.json]
#   1. proxy clearing: Docker's client config injects proxies into containers (control); a full mock run under
#      that config AND a polluted caller environment must still pass, with no proxy visible in the containers;
#   2. closed-port protection: with 127.0.0.1:9 occupied, the run stops before any mail test;
#   3. hard gate: a docker test double reports a leaked proxy; the run stops before database initialization
#      and no migration is executed.
set -Eeuo pipefail
IMG="${IMG:?}"; EXPECTED_SHA="${EXPECTED_SHA:?}"; HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${1:-$(mktemp -d)/delta.json}"
S="$HERE/r2-roundtrip-brevo.sh"; W="$(mktemp -d)"; chmod 700 "$W"; REAL_DOCKER="$(command -v docker)"
: "${MOTO_SERVER:?}" "${MOTO_PYTHON:?}"
ASSERTS=(); FAILED=0
check() { local ok=false; [ "$2" = "$3" ] && ok=true || FAILED=1; ASSERTS+=("$(python3 -c 'import json,sys;print(json.dumps({"check":sys.argv[1],"actual":sys.argv[2],"expected":sys.argv[3],"pass":sys.argv[4]=="true"}))' "$1" "$2" "$3" "$ok")"); echo "$([ $ok = true ] && echo PASS || echo FAIL)  $1  (actual=$2 expected=$3)"; }
cleanup() { set +e; [ -n "${HOLD:-}" ] && kill "$HOLD" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
drill_containers() { "$REAL_DOCKER" ps -a --format '{{.Names}}' | grep -c '^pneubrevo-' || true; }
mock() { # mock <result.json> [env assignments...]
  local out="$1"; shift; local rc=0
  env "$@" MODE=mock IMG="$IMG" EXPECTED_SHA="$EXPECTED_SHA" MOTO_SERVER="$MOTO_SERVER" MOTO_PYTHON="$MOTO_PYTHON" timeout 1200 bash "$S" "$out" > "$W/run.out" 2>&1 || rc=$?; echo "$rc"; }

# ---- 1. Proxy clearing under Docker client-config injection ---------------------------------------------
mkdir -p "$W/dockercfg"; printf '%s' '{"proxies":{"default":{"httpProxy":"http://127.0.0.1:1","httpsProxy":"http://127.0.0.1:1","ftpProxy":"http://127.0.0.1:1","allProxy":"http://127.0.0.1:1","noProxy":"none.invalid"}}}' > "$W/dockercfg/config.json"
check "control: Docker's client config injects proxy variables into a plain container" \
  "$(DOCKER_CONFIG="$W/dockercfg" "$REAL_DOCKER" run --rm --entrypoint sh "$IMG" -c 'env | grep -ciE "^(https?|all|ftp)_proxy=http://127.0.0.1:1"' || true)" "8"
rc="$(mock "$W/full.json" DOCKER_CONFIG="$W/dockercfg" HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1 http_proxy=http://127.0.0.1:1 \
  NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost DB_URL=postgresql://synthetic:synthetic@203.0.113.10:5432/not_the_drill)"
cp "$W/full.json" "$HERE/results/r2-brevo-mock-a2d85be-2437cc2.json" 2>/dev/null || true
check "full mock run under injected proxies + polluted caller environment: exit 0" "$rc" "0"
check "full mock run: every check PASS" "$(python3 -c 'import json,sys; a=json.load(open(sys.argv[1]))["assertions"]; print("%d/%d" % (sum(x["pass"] for x in a), len(a)))' "$W/full.json" 2>/dev/null || echo none)" \
  "$(python3 -c 'import json,sys; a=json.load(open(sys.argv[1]))["assertions"]; print("%d/%d" % (len(a), len(a)))' "$W/full.json" 2>/dev/null || echo all)"
check "full mock run: no proxy variable visible in the containers despite the injection" "$(grep -c '^PASS  mock and forced-failure runs: no proxy variable visible' "$W/run.out")" "1"
check "full mock run: closed-port guard passed before the mail tests" "$(grep -c 'forced-failure port' "$W/run.out")/$(grep -c '^PASS  mock 401: the backup command fails' "$W/run.out")" "0/1"

# ---- 2. Closed-port protection: 127.0.0.1:9 occupied ---------------------------------------------------------
python3 -c 'import socket,time;s=socket.socket();s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);s.bind(("127.0.0.1",9));s.listen(8);time.sleep(1200)' & HOLD=$!; sleep 1
rc="$(mock "$W/port.json")"; kill "$HOLD" 2>/dev/null || true; wait "$HOLD" 2>/dev/null || true; HOLD=""
check "port 9 occupied: refused, before any mail test, nothing left" \
  "$rc/$(grep -c 'forced-failure port is not a confirmed closed loopback port' "$W/run.out")/$(grep -c '^PASS  mock 401' "$W/run.out")/$(drill_containers)" "2/1/0/0"

# ---- 3. Hard gate: a leaked proxy reported by the probe stops the run before database initialization --------
mkdir -p "$W/shim"; cat > "$W/shim/docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$W/shim.log"
case "\$*" in *proxy-env.php*) echo '{"proxies_visible":["HTTPS_PROXY"],"no_proxy":"*"}'; exit 0;; esac
exec "$REAL_DOCKER" "\$@"
EOF
chmod +x "$W/shim/docker"; : > "$W/shim.log"
rc="$(mock "$W/gate.json" PATH="$W/shim:$PATH")"
check "leaked proxy detected: hard gate refuses before database initialization; no migrate run; nothing left" \
  "$rc/$(grep -c 'precondition failed before database initialization' "$W/run.out")/$(grep -c 'artisan migrate' "$W/shim.log")/$(drill_containers)" "2/1/0/0"

python3 - "$OUT" "$FAILED" "$IMG" "${ASSERTS[@]}" <<'PY'
import json, sys
out, failed, img, *a = sys.argv[1:]
json.dump({'rehearsal': 'r2-roundtrip-brevo safety delta (PR #36 a2d85be), synthetic', 'image': img, 'ok': failed == '0', 'assertions': [json.loads(x) for x in a]}, open(out, 'w'), indent=1)
print('result:', out, 'ok=%s' % (failed == '0'))
PY
[ "$FAILED" = 0 ]
