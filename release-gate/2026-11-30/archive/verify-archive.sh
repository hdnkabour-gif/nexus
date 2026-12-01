#!/usr/bin/env bash
# NEXUS release gate 2026-11-30: ISOLATED restore check of one R2 archive made by old-env-archive.sh.
# RUN IT IN WSL UBUNTU, with Docker Desktop's WSL integration on. No access to Railway or the live services.
#
#   ./verify-archive.sh <r2-endpoint> <bucket> <prefix> <tool-commit>
#   e.g. ./verify-archive.sh https://<account-id>.r2.cloudflarestorage.com fleetora-archive old-demo/20261201T090000Z/ 781ab81
#   The source inventory is read from ARCHIVE_RESULT.json stored with the archive (or EXPECT_FILE=<file holding
#   the printed ARCHIVE_RESULT line>, which takes precedence). An archive whose own run was not OK never passes.
#
# Secrets (R2 READ-ONLY key id + secret, archive passphrase) are typed at hidden prompts, kept only in this
# shell and passed to Docker BY NAME (-e VAR): never on a command line, never on disk, never printed.
# The restore database is a throwaway postgres:18 on a private Docker network with NO published port.
# Steps: download every object and check its SHA-256 -> app verify-backup -> app restore-backup into the empty
# database -> exact row counts -> decrypt + extract the raw volume copy and compare its SHA-256 tree ->
# a wrong passphrase must be refused -> the read key must NOT be able to write. Prints RESULT_JSON (counts and
# checksums only). Everything (containers, network, downloaded copy) is removed at the end.
set -Eeuo pipefail
ENDPOINT="${1:?R2 endpoint}"; BUCKET="${2:?bucket}"; PREFIX="${3:?prefix printed by ARCHIVE_RESULT}"; TOOL_SHA="${4:?tool commit: 781ab81 (old demo) or 3a2b28b (OCR TEST)}"
[[ "$PREFIX" == */ ]] || PREFIX="$PREFIX/"
command -v docker >/dev/null && docker info >/dev/null 2>&1 || { echo "Docker is not reachable: start Docker Desktop and enable WSL integration for this distro." >&2; exit 1; }
RUN="archverify-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"; NET="$RUN-net"; DB="$RUN-db"
ask() { local v; read -rsp "$2 (hidden): " v || { echo; echo "No input: run this script in an interactive terminal." >&2; exit 2; }; echo
        [ -n "$v" ] || { echo "Empty value: stopped." >&2; exit 2; }; printf -v "$1" '%s' "$v"; export "${1?}"; }
[ -n "${ARCHIVE_READ_KEY_ID:-}" ] || ask ARCHIVE_READ_KEY_ID "R2 READ-ONLY key: Access Key ID"
[ -n "${ARCHIVE_READ_SECRET:-}" ] || ask ARCHIVE_READ_SECRET "R2 READ-ONLY key: Secret Access Key"
[ -n "${BACKUP_PASSPHRASE:-}" ] || ask BACKUP_PASSPHRASE "Archive passphrase for $PREFIX"
export ARCHIVE_READ_KEY_ID ARCHIVE_READ_SECRET BACKUP_PASSPHRASE
DBPW="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"; export DBPW
TMPD="$(mktemp -d)"; chmod 755 "$TMPD"
cleanup() { docker rm -f "$DB" "$RUN-tool" >/dev/null 2>&1 || true; docker network rm "$NET" >/dev/null 2>&1 || true; rm -rf "$TMPD"; unset ARCHIVE_READ_KEY_ID ARCHIVE_READ_SECRET BACKUP_PASSPHRASE DBPW; }
trap cleanup EXIT
if [ -n "${EXPECT_FILE:-}" ]; then grep -o 'ARCHIVE_RESULT {.*' "$EXPECT_FILE" | tail -1 | cut -d' ' -f2- > "$TMPD/expect.json" || { echo "EXPECT_FILE has no ARCHIVE_RESULT line" >&2; exit 2; }; fi

cat > "$TMPD/program.sh" <<'SH'
set -Eeuo pipefail
trap 'echo "ERROR: tool step failed (line $LINENO): $BASH_COMMAND" >&2' ERR
for v in REQUESTS_CA_BUNDLE AWS_CA_BUNDLE PIP_CERT NODE_EXTRA_CA_CERTS; do [ -n "${!v:-}" ] || unset "$v"; done
if [ ! -d /app/server/dist ]; then
  echo "building the restore tools from rent-car-app $TOOL_SHA (first run: a few minutes)..." >&2
  export DEBIAN_FRONTEND=noninteractive
  # one command per line: any failure stops the run (set -e) and the ERR trap names the line
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl gnupg git >/dev/null
  install -d /usr/share/postgresql-common/pgdg
  curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
  echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt bookworm-pgdg main" > /etc/apt/sources.list.d/pgdg.list
  apt-get update -qq
  apt-get install -y -qq postgresql-client-16 postgresql-client-18 >/dev/null
  git clone -q https://github.com/hdnkabour-gif/rent-car-app /app
  cd /app
  git checkout -q "$TOOL_SHA"
  npm ci --include=dev --silent --no-audit --no-fund >/dev/null
  npm run build -w server --silent >/dev/null
  command -v psql >/dev/null
  test -f server/dist/src/scripts/restore-backup.js
fi
cd /app
echo "tools: rent-car-app $(git rev-parse --short=7 HEAD 2>/dev/null || echo prebuilt), $(psql --version)" >&2
node /opt/nexus/check.mjs download
FOLDERS=$(ls /work/dl | grep '^fleetora-backup-' || true)
[ "$(printf '%s\n' "$FOLDERS" | grep -c .)" = 1 ] || { echo "ERROR: expected exactly ONE fleetora-backup-* folder under $PREFIX, found: [$FOLDERS]. Use the exact prefix printed by ARCHIVE_RESULT." >&2; exit 3; }
FOLDER="$FOLDERS"; echo "backup folder: $FOLDER" >&2
node server/dist/src/scripts/verify-backup.js "/work/dl/$FOLDER" > /work/verify.out 2>&1 && V=0 || V=$?
DATABASE_URL="postgres://postgres:$DBPW@$DBHOST:5432/restore_target" FLEETORA_RESTORE_TARGET=restore_target STORAGE_DIR=/work/restored-files NODE_ENV=production \
  node server/dist/src/scripts/restore-backup.js "/work/dl/$FOLDER" > /work/restore.out 2>&1 && R=0 || R=$?
WRONG="wrong-$(node -e 'process.stdout.write(require("crypto").randomBytes(12).toString("hex"))')"
BACKUP_PASSPHRASE="$WRONG" node server/dist/src/scripts/verify-backup.js "/work/dl/$FOLDER" > /work/verify-wrong.out 2>&1 && WV=0 || WV=$?
COUNTS=$(PGPASSWORD="$DBPW" psql -h "$DBHOST" -U postgres -d restore_target -Atc "SELECT coalesce(json_object_agg(table_name, n ORDER BY table_name), '{}') FROM (SELECT table_name, (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM public.%I', table_name), false, true, '')))[1]::text::bigint AS n FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE') t")
echo "$COUNTS" > /work/counts.json
FILES=$( (find /work/restored-files -type f 2>/dev/null || true) | wc -l)
node /opt/nexus/check.mjs volume
WRONG="$WRONG" node /opt/nexus/check.mjs volume-wrong
node /opt/nexus/check.mjs probe
node /opt/nexus/check.mjs result "$FOLDER" "$V" "$R" "$WV" "$FILES"
[ "$V" = 0 ] || { echo "--- verify-backup (last lines)"; tail -5 /work/verify.out; }
[ "$R" = 0 ] || { echo "--- restore-backup (last lines)"; tail -5 /work/restore.out; }
SH

cat > "$TMPD/check.mjs" <<'JS'
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { createRequire } from 'node:module';
const E = process.env;
const req = createRequire('/app/server/package.json');
const { S3Client, ListObjectsV2Command, GetObjectCommand, HeadObjectCommand, PutObjectCommand, DeleteObjectCommand } = req('@aws-sdk/client-s3');
const s3 = new S3Client({ region: 'auto', endpoint: E.ENDPOINT, forcePathStyle: true, maxAttempts: 3,
  credentials: { accessKeyId: E.ARCHIVE_READ_KEY_ID, secretAccessKey: E.ARCHIVE_READ_SECRET },
  requestChecksumCalculation: 'WHEN_REQUIRED', responseChecksumValidation: 'WHEN_REQUIRED' });
const rd = (f) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const wr = (f, o) => fs.writeFileSync(f, JSON.stringify(o));
async function sha256Of(file) { const h = crypto.createHash('sha256'); for await (const c of fs.createReadStream(file)) h.update(c); return h.digest('hex'); }
// Same algorithm as old-env-archive.sh.
async function tree(root) {
  const lines = []; const c = { files: 0, dirs: 0, symlinks: 0, other: 0, bytes: 0 };
  async function walk(rel) {
    for (const n of (await fsp.readdir(rel ? path.join(root, rel) : root)).sort()) {
      const r = rel ? `${rel}/${n}` : n; const p = path.join(root, r); const st = await fsp.lstat(p);
      if (st.isDirectory()) { c.dirs++; lines.push(`D\0${r}\n`); await walk(r); }
      else if (st.isFile()) { c.files++; c.bytes += st.size; lines.push(`F\0${r}\0${st.size}\0${await sha256Of(p)}\n`); }
      else if (st.isSymbolicLink()) { c.symlinks++; lines.push(`L\0${r}\0${await fsp.readlink(p)}\n`); }
      else c.other++;
    }
  }
  await walk('');
  lines.sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)));
  const h = crypto.createHash('sha256'); for (const l of lines) h.update(l);
  return { ...c, tree_sha256: h.digest('hex') };
}
async function download() {
  let n = 0, bytes = 0; const bad = [], noMeta = []; let token;
  do {
    const page = await s3.send(new ListObjectsV2Command({ Bucket: E.BUCKET, Prefix: E.PREFIX, ContinuationToken: token }));
    for (const o of page.Contents ?? []) {
      const rel = o.Key.slice(E.PREFIX.length); if (!rel || rel.endsWith('/')) continue;
      const p = path.join('/work/dl', rel); await fsp.mkdir(path.dirname(p), { recursive: true });
      const g = await s3.send(new GetObjectCommand({ Bucket: E.BUCKET, Key: o.Key }));
      await pipeline(g.Body, fs.createWriteStream(p, { mode: 0o600 }));
      const meta = (await s3.send(new HeadObjectCommand({ Bucket: E.BUCKET, Key: o.Key }))).Metadata?.sha256;
      const got = await sha256Of(p); n++; bytes += fs.statSync(p).size;
      if (!meta) noMeta.push(rel); else if (meta !== got) bad.push(rel);
    }
    token = page.IsTruncated ? page.NextContinuationToken : undefined;
  } while (token);
  // The app's completion marker lists every object with its SHA-256: all must be present and identical.
  const markers = []; for (const d of fs.existsSync('/work/dl') ? fs.readdirSync('/work/dl') : []) {
    const m = rd(path.join('/work/dl', d, 'COMPLETE.json')); if (!m) continue;
    let ok = true; for (const o of m.objects || []) { const p = path.join('/work/dl', d, o.path); if (!fs.existsSync(p) || (await sha256Of(p)) !== o.sha256) ok = false; }
    markers.push({ folder: d, objects: (m.objects || []).length, ok });
  }
  wr('/work/download.json', { objects: n, bytes, sha256_mismatches: bad, without_sha256_metadata: noMeta, complete_markers: markers });
  process.stderr.write(`downloaded: ${n} objects, ${bytes} bytes, ${bad.length} SHA-256 mismatch(es)\n`);
}
function volumeFolder() { const v = (fs.existsSync('/work/dl') ? fs.readdirSync('/work/dl') : []).filter((d) => d.startsWith('volume-')); return v.length === 1 ? v[0] : (v.length ? 'MANY' : null); }
async function decrypt(meta, encFile, pass, outFile) {
  const size = fs.statSync(encFile).size; const fd = fs.openSync(encFile, 'r');
  const header = Buffer.alloc(35); fs.readSync(fd, header, 0, 35, 0); const tag = Buffer.alloc(16); fs.readSync(fd, tag, 0, 16, size - 16); fs.closeSync(fd);
  if (header.subarray(0, 7).toString() !== 'NXVOL1\n') throw new Error('not a nexus-volume-1 file');
  const salt = header.subarray(7, 23), iv = header.subarray(23, 35);
  if (salt.toString('hex') !== meta.kdf.salt) throw new Error('salt differs from volume.json');
  const key = crypto.scryptSync(pass, salt, 32, { N: meta.kdf.N, r: meta.kdf.r, p: meta.kdf.p, maxmem: 128 * 1024 * 1024 });
  const d = crypto.createDecipheriv('aes-256-gcm', key, iv); d.setAAD(header); d.setAuthTag(tag);
  const th = crypto.createHash('sha256'); let n = 0;
  const tap = new Transform({ transform(ch, _e, cb) { th.update(ch); n += ch.length; cb(null, ch); } });
  await pipeline(fs.createReadStream(encFile, { start: 35, end: size - 17 }), d, tap, fs.createWriteStream(outFile, { mode: 0o600 }));
  return { tar_sha256: th.digest('hex'), tar_bytes: n };
}
async function volume() {
  const f = volumeFolder(); if (!f || f === 'MANY') { wr('/work/volume.json', { present: false, folder: f }); return; }
  const dir = path.join('/work/dl', f); const meta = rd(path.join(dir, 'volume.json'));
  const r = { present: true, folder: f, format: meta?.format ?? null };
  try {
    r.enc_sha256_match = (await sha256Of(path.join(dir, 'volume.tar.enc'))) === meta.enc_sha256;
    const t = await decrypt(meta, path.join(dir, 'volume.tar.enc'), E.BACKUP_PASSPHRASE, '/work/volume.tar');
    r.tar_sha256_match = t.tar_sha256 === meta.tar_sha256 && t.tar_bytes === meta.tar_bytes;
    await fsp.mkdir('/work/volume', { recursive: true });
    const x = spawnSync('tar', ['--numeric-owner', '-xf', '/work/volume.tar', '-C', '/work/volume'], { encoding: 'utf8' });
    if (x.status !== 0) throw new Error(`tar extract exit ${x.status}`);
    fs.rmSync('/work/volume.tar');
    const tr = await tree('/work/volume');
    Object.assign(r, { files: tr.files, dirs: tr.dirs, bytes: tr.bytes, tree_sha256: tr.tree_sha256, expected_files: meta.files, expected_bytes: meta.bytes,
      tree_sha256_match: tr.tree_sha256 === meta.tree_sha256 && tr.files === meta.files && tr.bytes === meta.bytes });
  } catch (e) { r.error = e.message; }
  r.ok = Boolean(r.enc_sha256_match && r.tar_sha256_match && r.tree_sha256_match);
  wr('/work/volume.json', r);
}
async function volumeWrong() {
  const f = volumeFolder(); if (!f || f === 'MANY') { wr('/work/volume-wrong.json', { refused: null }); return; }
  const dir = path.join('/work/dl', f); const meta = rd(path.join(dir, 'volume.json'));
  try { await decrypt(meta, path.join(dir, 'volume.tar.enc'), E.WRONG, '/work/wrong.tar'); wr('/work/volume-wrong.json', { refused: false }); }
  catch { wr('/work/volume-wrong.json', { refused: true }); }
  fs.rmSync('/work/wrong.tar', { force: true });
}
async function probe() {
  // The READ-ONLY key must not be able to write: a tiny probe object must be refused (403).
  const key = `${E.PREFIX}scope-probe-${crypto.randomBytes(6).toString('hex')}`;
  try {
    await s3.send(new PutObjectCommand({ Bucket: E.BUCKET, Key: key, Body: Buffer.from('probe') }));
    try { await s3.send(new DeleteObjectCommand({ Bucket: E.BUCKET, Key: key })); } catch { /* reported below */ }
    wr('/work/probe.json', { read_key_write: 'ALLOWED' });
  } catch (e) { const s = e?.$metadata?.httpStatusCode; wr('/work/probe.json', { read_key_write: s === 403 ? 'denied' : `error ${s ?? e.name}` }); }
}
function result(folder, v, r, wv, files) {
  const d = rd('/work/download.json') || {}; const vol = rd('/work/volume.json') || {}; const vw = rd('/work/volume-wrong.json') || {}; const pr = rd('/work/probe.json') || {};
  const counts = rd('/work/counts.json') || {}; const manifestFile = path.join('/work/dl', folder, 'manifest.json');
  const out = { prefix: E.PREFIX, folder, objects: d.objects, bytes: d.bytes, sha256_mismatches: d.sha256_mismatches, without_sha256_metadata: d.without_sha256_metadata,
    complete_marker_ok: (d.complete_markers || []).some((m) => m.folder === folder && m.ok),
    manifest_sha256: fs.existsSync(manifestFile) ? crypto.createHash('sha256').update(fs.readFileSync(manifestFile)).digest('hex') : null,
    verify_exit: Number(v), restore_exit: Number(r), restored_files: Number(files), restored_tables: Object.keys(counts).length,
    restored_rows: Object.values(counts).reduce((a, b) => a + Number(b), 0), table_counts: counts,
    volume: vol, wrong_passphrase_refused: { app_backup: Number(wv) !== 0, volume: vw.refused }, read_key_write: pr.read_key_write ?? null };
  out.ok = out.verify_exit === 0 && out.restore_exit === 0 && !(d.sha256_mismatches || []).length && d.objects > 0 && out.complete_marker_ok
    && vol.ok === true && out.wrong_passphrase_refused.app_backup && vw.refused === true;
  out.read_key_scope_ok = out.read_key_write === 'denied';
  const ex = rd('/opt/nexus/expect.json') || rd('/work/dl/ARCHIVE_RESULT.json');
  out.expectation_from = rd('/opt/nexus/expect.json') ? 'EXPECT_FILE' : (ex ? 'ARCHIVE_RESULT.json stored with the archive' : null);
  if (!ex) out.ok = false;
  if (ex) {
    const src = ex.source || {}; const diff = {};
    for (const t of new Set([...Object.keys(src.table_counts || {}), ...Object.keys(counts)])) if (Number(src.table_counts?.[t] ?? -1) !== Number(counts[t] ?? -1)) diff[t] = { source: src.table_counts?.[t] ?? null, restored: counts[t] ?? null };
    out.source_match = { app_folder: ex.app_backup?.folder === folder, volume_folder: ex.volume?.folder === vol.folder, table_counts: Object.keys(diff).length === 0, differences: diff,
      volume_tree: Boolean(vol.tree_sha256) && vol.tree_sha256 === src.volume_tree_sha256 && vol.tree_sha256 === ex.volume?.tree_sha256, registered_files: Number(files) === Number(src.registered_files) };
    out.source_match.archive_run_ok = ex.ok === true;
    out.source_match.ok = out.source_match.app_folder && out.source_match.volume_folder && out.source_match.table_counts && out.source_match.volume_tree && out.source_match.registered_files && out.source_match.archive_run_ok;
    out.ok = out.ok && out.source_match.ok;
  }
  process.stdout.write(`RESULT_JSON ${JSON.stringify(out)}\n`);
  process.stdout.write(out.ok ? `RESTORE CHECK PASSED for ${E.PREFIX}${ex ? ' (matches the source inventory)' : ''}.\n` : `RESTORE CHECK NOT PASSED for ${E.PREFIX}: send the RESULT_JSON line (no secret in it).\n`);
  if (!out.read_key_scope_ok) process.stdout.write(`WARNING: the read key is not proven read-only (${out.read_key_write}). Fix its permissions in Cloudflare.\n`);
}
const [cmd, ...a] = process.argv.slice(2);
try {
  if (cmd === 'download') await download(); else if (cmd === 'volume') await volume(); else if (cmd === 'volume-wrong') await volumeWrong();
  else if (cmd === 'probe') await probe(); else if (cmd === 'result') result(...a); else throw new Error(`unknown step ${cmd}`);
} catch (e) { process.stderr.write(`FAILED (${cmd}): ${e.message}\n`); process.exit(1); }
JS

docker network create "$NET" >/dev/null
POSTGRES_PASSWORD="$DBPW" docker run -d --name "$DB" --network "$NET" -e POSTGRES_PASSWORD -e POSTGRES_DB=restore_target postgres:18 >/dev/null   # no -p: never published
for i in $(seq 60); do docker exec "$DB" pg_isready -U postgres -d restore_target >/dev/null 2>&1 && break; sleep 1; done; sleep 2
# shellcheck disable=SC2086
docker run --name "$RUN-tool" --rm --network "$NET" -v "$TMPD:/opt/nexus:ro" \
  -e ENDPOINT="$ENDPOINT" -e BUCKET="$BUCKET" -e PREFIX="$PREFIX" -e TOOL_SHA="$TOOL_SHA" -e DBHOST="$DB" \
  -e ARCHIVE_READ_KEY_ID -e ARCHIVE_READ_SECRET -e BACKUP_PASSPHRASE -e DBPW ${TOOL_EXTRA:-} \
  --entrypoint bash "${TOOL_IMAGE:-node:22-bookworm}" /opt/nexus/program.sh
