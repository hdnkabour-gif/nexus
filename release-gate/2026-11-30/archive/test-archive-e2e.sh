#!/usr/bin/env bash
# Rehearsal of old-env-archive.sh + verify-archive.sh with SYNTHETIC data only (no Railway, no R2):
# a simulated old app service (image built by verify-archive.sh's own build steps at the old commit),
# a postgres:18 source on a private network, a local S3 stand-in (moto, which does NOT enforce key scopes).
#   test-archive-e2e.sh <tool-image built at the old commit> <moto_server path> <moto python path>
# Cases: old-demo layout (STORAGE_DIR=/data/files + an unregistered file), OCR TEST layout (STORAGE_DIR=/data),
# wrong passphrase at restore, writes during the window, a missing registered file (inventory must STOP).
set -Eeuo pipefail
IMG="${1:?tool image}"; MOTO="${2:?moto_server}"; MPY="${3:?python with boto3}"
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="${OUT_DIR:-$HERE/results}"; mkdir -p "$OUT"
R="arch-e2e-$(od -An -N3 -tx1 /dev/urandom | tr -d ' \n')"; NET="$R-net"; PW="$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
S3P=$(python3 -c 'import socket;s=socket.socket();s.bind(("0.0.0.0",0));print(s.getsockname()[1])')
PASS="synthetic-pass-$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"; EP="http://host.docker.internal:$S3P"
"$MOTO" -H 0.0.0.0 -p "$S3P" > "$OUT/.moto.log" 2>&1 & MP=$!
cleanup() { kill "$MP" 2>/dev/null || true; for c in "$R-src" "$R-demo" "$R-ocr"; do [ "$(docker inspect -f '{{index .Config.Labels "nexus.disposable"}}' "$c" 2>/dev/null)" = "$R" ] && docker rm -f "$c" >/dev/null; done
  docker volume rm "$R-vdemo" "$R-vocr" >/dev/null 2>&1 || true; docker network rm "$NET" >/dev/null 2>&1 || true; rm -f "$OUT/.moto.log"; }
trap cleanup EXIT
sleep 3; "$MPY" -c "import boto3;boto3.client('s3',endpoint_url='http://127.0.0.1:$S3P',aws_access_key_id='testkey',aws_secret_access_key='testsecret',region_name='us-east-1').create_bucket(Bucket='fleetora-archive')"
docker network create "$NET" >/dev/null
docker run -d --name "$R-src" --label nexus.disposable="$R" --network "$NET" -e POSTGRES_PASSWORD="$PW" -e POSTGRES_DB=railway postgres:18 >/dev/null
for i in $(seq 60); do docker exec "$R-src" pg_isready -U postgres -d railway >/dev/null 2>&1 && break; sleep 1; done; sleep 2
pass=0; fail=0; ok() { echo "PASS $1"; pass=$((pass+1)); }; ko() { echo "FAIL $1"; fail=$((fail+1)); }

app() { # $1 name  $2 STORAGE_DIR  $3 db name  $4 Railway service id  $5 Railway environment id
  docker exec "$R-src" psql -U postgres -qc "CREATE DATABASE $3" >/dev/null
  docker volume create "$R-v$1" >/dev/null
  docker run -d --name "$R-$1" --label nexus.disposable="$R" --network "$NET" --add-host host.docker.internal:host-gateway -v "$R-v$1:/data" \
    -e DATABASE_URL="postgres://postgres:$PW@$R-src:5432/$3" -e STORAGE_DIR="$2" -e RAILWAY_VOLUME_MOUNT_PATH=/data -e NODE_ENV=production \
    -e RAILWAY_GIT_COMMIT_SHA=synthetic000000 -e RAILWAY_SERVICE_ID="$4" -e RAILWAY_ENVIRONMENT_ID="$5" -e RAILWAY_SERVICE_NAME="sim-$1" \
    -e RAILWAY_ENVIRONMENT_NAME=simulated -e RAILWAY_PROJECT_NAME=simulated -e RAILWAY_VOLUME_NAME="sim-$1-volume" --entrypoint sleep "$IMG" infinity >/dev/null
  docker exec "$R-$1" bash -c 'cd /app && node server/dist/src/scripts/migrate.js >/dev/null && mkdir -p /data/lost+found && chmod 700 /data/lost+found'
  docker exec "$R-$1" bash -c 'set -e; cd /tmp; head -c 300000 /dev/urandom > f.pdf; S=$(sha256sum f.pdf | cut -c1-64); mkdir -p "$STORAGE_DIR/${S:0:2}"; mv f.pdf "$STORAGE_DIR/${S:0:2}/$S"
    psql "$DATABASE_URL" -qc "INSERT INTO branches(code,name,city) VALUES ('"'"'SYN'"'"','"'"'Synthetic branch'"'"','"'"'Casablanca'"'"');
      INSERT INTO users(email,full_name,role_code,password_hash) VALUES ('"'"'synthetic@example.invalid'"'"','"'"'Synthetic'"'"','"'"'manager'"'"','"'"'x'"'"');
      INSERT INTO stored_files(storage_key,sha256,size_bytes,mime_type,uploaded_by) SELECT '"'"'${S:0:2}/$S'"'"','"'"'$S'"'"',300000,'"'"'application/pdf'"'"',id FROM users LIMIT 1;"
    mkdir -p /data/notes; echo "unregistered synthetic file" > /data/notes/orphan.txt' >/dev/null
  docker cp "$HERE/old-env-archive.sh" "$R-$1:/tmp/old-env-archive.sh"
}
archive() { printf 'testkey\ntestsecret\n%s\n%s\n' "$PASS" "$PASS" | docker exec -i -e NEXUS_TEST_ENDPOINT=1 "$R-$1" bash /tmp/old-env-archive.sh archive "$2" "$EP" > "$OUT/$3" 2>&1; }
verify() { # $1 prefix $2 out $3 passphrase
  ARCHIVE_READ_KEY_ID=testkey ARCHIVE_READ_SECRET=testsecret BACKUP_PASSPHRASE="$3" TOOL_IMAGE="$IMG" TOOL_EXTRA="--add-host host.docker.internal:host-gateway" \
    EXPECT_FILE="${4:-}" "$HERE/verify-archive.sh" "$EP" fleetora-archive "$1" 781ab81 < /dev/null > "$OUT/$2" 2>&1 || true; }

echo "== case 1: old-demo layout (STORAGE_DIR=/data/files, one unregistered file)"
app demo /data/files demo b9f4e6a5-cd80-4707-9efd-47f809894f9f 50ee0d5b-fd0c-4f9b-a209-d083b9e1c9d4
set +e; docker exec "$R-demo" bash /tmp/old-env-archive.sh inventory ocr-test > "$OUT/e2e-demo-wrong-target.out" 2>&1; rc=$?; set -e
[ "$rc" = 65 ] && grep -q 'STOP: wrong target' "$OUT/e2e-demo-wrong-target.out" && ok "wrong label/service => exit 65, nothing done" || ko "wrong target rc=$rc"
set +e; docker exec -e RAILWAY_SERVICE_ID= "$R-demo" bash /tmp/old-env-archive.sh inventory old-demo > "$OUT/e2e-demo-no-railway-id.out" 2>&1; rc=$?; set -e
[ "$rc" = 65 ] && grep -q 'no id' "$OUT/e2e-demo-no-railway-id.out" && ok "shell without the Railway service id => exit 65, nothing done" || ko "no railway id rc=$rc"
set +e; docker exec -e DATABASE_URL= -e STORAGE_DIR= "$R-demo" bash /tmp/old-env-archive.sh inventory old-demo > "$OUT/e2e-demo-env-fallback.out" 2>&1; rc=$?; set -e
[ "$rc" = 0 ] && grep -q 'loaded from the running app process' "$OUT/e2e-demo-env-fallback.out" && ok "SSH shell without service variables: loaded from the app process, inventory ok" || ko "env fallback rc=$rc"
docker exec "$R-demo" bash /tmp/old-env-archive.sh inventory old-demo > "$OUT/e2e-demo-inventory.out" 2>&1 && ok "inventory exit 0" || ko "inventory"
[ "$(grep -o 'INVENTORY_JSON .*' "$OUT/e2e-demo-inventory.out" | cut -d' ' -f2- | python3 -c 'import json,sys;print(json.load(sys.stdin)["volume"]["not_registered"])')" = 1 ] && ok "inventory sees 1 unregistered file" || ko "unregistered count"
archive demo old-demo e2e-demo-archive.out && ok "archive exit 0" || ko "archive exit"
grep -q '^ARCHIVE_RESULT ' "$OUT/e2e-demo-archive.out" && A=$(grep '^ARCHIVE_RESULT ' "$OUT/e2e-demo-archive.out") || A=""
PFX=$(echo "$A" | cut -d' ' -f2- | python3 -c 'import json,sys;print(json.load(sys.stdin)["prefix"])')
echo "$A" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d["ok"] and d["quiet_window"]["ok"] and d["app_backup"]["staging_removed"] and d["volume"]["files"]==2 and d["quiet_window"]["table_changes"]=={"backup_runs":1};print("archive:",d["app_backup"]["folder"],d["volume"]["folder"],"objects",d["app_backup"]["objects"],"quiet",d["quiet_window"])' && ok "archive result ok, quiet window, only backup_runs +1, volume 2 files" || ko "archive result"
docker exec "$R-demo" bash -c 'ls /tmp/nexus-archive/staging 2>/dev/null | wc -l' | grep -qx 0 && ok "no staging left in /tmp" || ko "staging left"
docker exec "$R-demo" bash -c 'ls -A /data | sort | tr "\n" " "' | grep -qx 'files lost+found notes ' && ok "volume untouched (no staging on /data)" || ko "volume content changed"
verify "$PFX" e2e-demo-verify.out "$PASS" "$OUT/e2e-demo-archive.out"
grep '^RESULT_JSON ' "$OUT/e2e-demo-verify.out" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);tc=d.pop("table_counts");print({k:d[k] for k in ("ok","objects","restored_tables","restored_rows","restored_files","complete_marker_ok","wrong_passphrase_refused","read_key_write")},"volume",{k:d["volume"].get(k) for k in ("ok","files","bytes","tree_sha256_match")},"source_match",d["source_match"]["ok"]);assert d["ok"] and d["source_match"]["ok"] and tc["branches"]==1 and d["restored_files"]==1' && ok "isolated restore: ok, matches source inventory, wrong passphrase refused" || ko "verify"
verify "$PFX" e2e-demo-verify-wrongpass.out "not-the-passphrase-$PASS"
grep '^RESULT_JSON ' "$OUT/e2e-demo-verify-wrongpass.out" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d["ok"] is False and d["verify_exit"]!=0 and d["restore_exit"]!=0 and not d["volume"].get("ok");print("wrong passphrase: verify",d["verify_exit"],"restore",d["restore_exit"],"volume",d["volume"].get("error"))' && ok "restore with a wrong passphrase fails" || ko "wrong passphrase"

echo "== case 2: OCR TEST layout (STORAGE_DIR=/data: staging must not be on /data)"
app ocr /data ocr f987df3a-973b-4f0a-b8ca-40fdc84f4018 e1eff892-e265-46b2-8f96-061373cddc46
archive ocr ocr-test e2e-ocr-archive.out && ok "ocr archive exit 0" || ko "ocr archive"
P2=$(grep '^ARCHIVE_RESULT ' "$OUT/e2e-ocr-archive.out" | cut -d' ' -f2- | python3 -c 'import json,sys;print(json.load(sys.stdin)["prefix"])')
verify "$P2" e2e-ocr-verify.out "$PASS"
grep '^RESULT_JSON ' "$OUT/e2e-ocr-verify.out" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d["ok"] and d["source_match"]["ok"] and d["expectation_from"].startswith("ARCHIVE_RESULT.json");print("ocr verify ok, volume files",d["volume"]["files"],"expectation:",d["expectation_from"])' && ok "ocr isolated restore matches the source (ARCHIVE_RESULT.json read from the archive, no copy-paste)" || ko "ocr verify"

echo "== case 3: writes during the window must be detected"
( for i in $(seq 200); do docker exec "$R-src" psql -U postgres -d demo -qc "INSERT INTO branches(code,name,city) VALUES ('W$i','Write $i','Rabat')" >/dev/null 2>&1; sleep 0.2; done ) & WP=$!
archive demo old-demo e2e-demo-archive-writes.out || true; kill "$WP" 2>/dev/null || true; wait "$WP" 2>/dev/null || true
grep '^ARCHIVE_RESULT ' "$OUT/e2e-demo-archive-writes.out" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d["ok"] is False and d["quiet_window"]["ok"] is False;print("detected:",d["quiet_window"]["table_changes"])' && ok "writes during the window => NOT COMPLETE" || ko "writes not detected"
P3=$(grep '^ARCHIVE_RESULT ' "$OUT/e2e-demo-archive-writes.out" | cut -d' ' -f2- | python3 -c 'import json,sys;print(json.load(sys.stdin)["prefix"])')
verify "$P3" e2e-demo-verify-writes.out "$PASS"
grep '^RESULT_JSON ' "$OUT/e2e-demo-verify-writes.out" | cut -d' ' -f2- | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d["ok"] is False and d["source_match"]["archive_run_ok"] is False;print("restore of the non-quiet archive refused as the archive of record")' && ok "verify refuses an archive whose run was not OK" || ko "verify accepted a non-quiet archive"

echo "== case 4: a missing registered file stops the inventory before any secret is asked"
docker exec "$R-demo" bash -c 'psql "$DATABASE_URL" -qc "INSERT INTO stored_files(storage_key,sha256,size_bytes,mime_type,uploaded_by) SELECT '"'"'ff/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'"'"','"'"'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'"'"',1,'"'"'application/pdf'"'"',id FROM users LIMIT 1"'
set +e; archive demo old-demo e2e-demo-archive-missing.out; rc=$?; set -e
[ "$rc" = 5 ] && grep -q 'STOP: registered files are missing' "$OUT/e2e-demo-archive-missing.out" && grep -q 'Nothing was archived' "$OUT/e2e-demo-archive-missing.out" && ! grep -q '^ARCHIVE_RESULT' "$OUT/e2e-demo-archive-missing.out" && ok "missing file => exit 5 before secrets" || ko "missing file rc=$rc"

echo "== leak check"
L=$(cat "$OUT"/e2e-*.out | grep -c -e testsecret -e "$PASS" -e "$PW" || true); [ "$L" = 0 ] && ok "no secret in any output" || ko "secret leaked ($L)"
echo "RESULT: $pass passed, $fail failed"
[ "$fail" = 0 ]
