#!/usr/bin/env bash
# NEXUS release gate 2026-11-30: archive of an OLD Rent Car environment (old demo, OCR TEST).
# RUN IT INSIDE THE OLD APP SERVICE, through `railway ssh` (bash, folder /app). Owner only.
#
#   bash old-env-archive.sh inventory <old-demo|ocr-test>
#       READ-ONLY. Database: version, size, exact row counts (one READ ONLY transaction), migrations.
#       Files: the app's own files-report (read-only) + every registered file checked against its SHA-256.
#       Volume: file/dir counts, bytes, SHA-256 tree digest, files not registered in stored_files.
#       Free space for staging in /tmp. Prints INVENTORY_JSON (counts and checksums only).
#
#   bash old-env-archive.sh archive <old-demo|ocr-test> <r2-endpoint> [bucket, default fleetora-archive]
#       1 inventory  2 hidden prompts: R2 WRITE key id + secret, NEW archive passphrase (twice)
#       3 the app's own backup.js: pg_dump snapshot + registered files, encrypted, uploaded, checked object
#         by object, staging copy removed  4 raw encrypted copy of the WHOLE volume (tar -> AES-256-GCM,
#         scrypt key), uploaded and checked  5 key scope probe (other buckets must be refused)
#       6 secrets unset, inventory again, comparison. Prints ARCHIVE_RESULT.
#
# What it changes: the app's backup.js adds ONE row to backup_runs (its own record of the run); nothing else
# in the database; nothing on the volume (staging is /tmp/nexus-archive, removed at the end). It never
# deletes or modifies old data, never prints a secret, never writes a secret to disk.
set -Eeuo pipefail
MODE="${1:-}"; LABEL="${2:-}"
case "$MODE" in inventory|archive) ;; *) echo "usage: bash old-env-archive.sh inventory|archive old-demo|ocr-test [r2-endpoint] [bucket]" >&2; exit 64;; esac
case "$LABEL" in old-demo|ocr-test) ;; *) echo "label must be old-demo or ocr-test" >&2; exit 64;; esac
# Service variables: an SSH shell normally has them; if not, take them from the running app process (never printed).
if [ -z "${DATABASE_URL:-}" ] && [ -r /proc/1/environ ]; then
  while IFS= read -r -d '' kv; do n="${kv%%=*}"; if [[ "$n" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && [ -z "${!n:-}" ]; then export "$kv"; fi; done < /proc/1/environ
  echo "Service variables loaded from the running app process."
fi
# Exact target (read-only discovery 2026-11-30): refuse any other service, including the new CLIENT services.
case "$LABEL" in
  old-demo) EXP_SVC=b9f4e6a5-cd80-4707-9efd-47f809894f9f; EXP_ENV=50ee0d5b-fd0c-4f9b-a209-d083b9e1c9d4 ;;
  ocr-test) EXP_SVC=f987df3a-973b-4f0a-b8ca-40fdc84f4018; EXP_ENV=e1eff892-e265-46b2-8f96-061373cddc46 ;;
esac
if [ "${RAILWAY_SERVICE_ID:-}" != "$EXP_SVC" ] || [ "${RAILWAY_ENVIRONMENT_ID:-}" != "$EXP_ENV" ]; then
  echo "STOP: wrong target. This shell is service '${RAILWAY_SERVICE_NAME:-?}' (${RAILWAY_SERVICE_ID:-no id}) in environment '${RAILWAY_ENVIRONMENT_NAME:-?}', not the $LABEL service $EXP_SVC in environment $EXP_ENV. Nothing was done." >&2
  exit 65
fi
echo "Target confirmed: $LABEL = project '${RAILWAY_PROJECT_NAME:-?}' / environment '${RAILWAY_ENVIRONMENT_NAME:-?}' / service '${RAILWAY_SERVICE_NAME:-?}' ($RAILWAY_SERVICE_ID), volume '${RAILWAY_VOLUME_NAME:-?}'."
[ -f /app/server/dist/src/scripts/backup.js ] && [ -f /app/server/dist/src/backup/offsite.js ] || { echo "STOP: this is not the Rent Car app service (/app/server/dist missing)." >&2; exit 64; }
[ -n "${DATABASE_URL:-}" ] || { echo "STOP: DATABASE_URL is not set: open this shell with railway ssh on the app service." >&2; exit 64; }
[ -n "${STORAGE_DIR:-}" ] || { echo "STOP: STORAGE_DIR is not set in this service." >&2; exit 64; }
export LABEL VOLUME_ROOT="${VOLUME_ROOT:-${RAILWAY_VOLUME_MOUNT_PATH:-/data}}"
WORK=/tmp/nexus-archive; STAGE="$WORK/staging"
umask 077; mkdir -p "$WORK"; JS="$WORK/nexus-archive.mjs"
cat > "$JS" <<'JS'
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { createRequire } from 'node:module';
const B = '/app/server/dist/src/backup/';
const E = process.env;
const say = (s) => process.stdout.write(`${s}\n`);
const mb = (n) => `${(Number(n) / 1e6).toFixed(1)} MB`;
async function sha256Of(file) { const h = crypto.createHash('sha256'); for await (const c of fs.createReadStream(file)) h.update(c); return h.digest('hex'); }
// Same algorithm as verify-archive.sh: sorted lines D<path> / F<path><size><sha256> / L<path><target>.
async function tree(root) {
  const lines = []; const c = { files: 0, dirs: 0, symlinks: 0, other: 0, bytes: 0 }; const files = [];
  async function walk(rel) {
    for (const n of (await fsp.readdir(rel ? path.join(root, rel) : root)).sort()) {
      const r = rel ? `${rel}/${n}` : n; const p = path.join(root, r); const st = await fsp.lstat(p);
      if (st.isDirectory()) { c.dirs++; lines.push(`D\0${r}\n`); await walk(r); }
      else if (st.isFile()) { c.files++; c.bytes += st.size; files.push(r); lines.push(`F\0${r}\0${st.size}\0${await sha256Of(p)}\n`); }
      else if (st.isSymbolicLink()) { c.symlinks++; lines.push(`L\0${r}\0${await fsp.readlink(p)}\n`); }
      else c.other++;
    }
  }
  await walk('');
  lines.sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)));
  const h = crypto.createHash('sha256'); for (const l of lines) h.update(l);
  return { ...c, tree_sha256: h.digest('hex'), files_list: files };
}
function avail(p) { try { const s = fs.statfsSync(p); return Number(s.bavail) * Number(s.bsize); } catch { return null; } }

async function inventory(out) {
  const { toolPool } = await import(B + 'backup.js');
  const storage = path.resolve(E.STORAGE_DIR); const root = path.resolve(E.VOLUME_ROOT);
  const pool = toolPool(E.DATABASE_URL); const db = await pool.connect();
  let v, names, counts = {}, total = 0, mig = { c: null, m: null }, stored = [], writes = {}, others = [];
  try {
    await db.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
    v = (await db.query(`SELECT current_setting('server_version') v, current_database() d, pg_database_size(current_database())::bigint s`)).rows[0];
    names = (await db.query(`SELECT table_name n FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE' ORDER BY 1`)).rows.map((r) => r.n);
    for (const n of names) { const k = Number((await db.query(`SELECT count(*)::bigint c FROM public.${db.escapeIdentifier(n)}`)).rows[0].c); counts[n] = k; total += k; }
    if (names.includes('schema_migrations')) mig = (await db.query('SELECT count(*)::int c, max(version) m FROM schema_migrations')).rows[0];
    if (names.includes('stored_files')) stored = (await db.query('SELECT storage_key k, sha256 s, size_bytes b FROM stored_files')).rows;
    for (const r of (await db.query(`SELECT relname n, (n_tup_ins+n_tup_upd+n_tup_del)::bigint w FROM pg_stat_user_tables WHERE schemaname='public'`)).rows) writes[r.n] = Number(r.w);
    // pg_dump takes only the app database: any OTHER database on this server is reported (not archived).
    others = (await db.query(`SELECT datname n, pg_database_size(datname)::bigint s FROM pg_database WHERE NOT datistemplate AND datname <> current_database() ORDER BY 1`)).rows.map((r) => ({ name: r.n, size_bytes: Number(r.s) }));
    await db.query('COMMIT');
  } finally { db.release(); await pool.end(); }
  const reg = { ok: 0, missing: 0, damaged: 0, bytes: 0 };
  for (const f of stored) {
    reg.bytes += Number(f.b); const p = path.join(storage, f.k);
    if (!fs.existsSync(p)) reg.missing++; else if ((await sha256Of(p)) !== f.s) reg.damaged++; else reg.ok++;
  }
  const vol = fs.existsSync(root) ? await tree(root) : null;
  const keys = new Set(stored.map((f) => f.k)); let unregistered = 0;
  if (vol) for (const r of vol.files_list) { const abs = path.join(root, r); const rel = path.relative(storage, abs); if (rel.startsWith('..') || path.isAbsolute(rel) || !keys.has(rel)) unregistered++; }
  const fr = spawnSync('node', ['server/dist/src/scripts/files-report.js', '--json'], { cwd: '/app', encoding: 'utf8', env: { ...E, BACKUP_DIR: '' } });
  let frCounts = null; try { frCounts = JSON.parse(fr.stdout).counts; } catch { /* reported by exit code */ }
  const need = Number(v.s) + (vol ? vol.bytes : 0); const tmpAvail = avail('/tmp');
  const inv = {
    label: E.LABEL, at: new Date().toISOString(), app_commit: (E.RAILWAY_GIT_COMMIT_SHA || '').slice(0, 12) || null, node: process.version,
    storage_dir: storage, volume_root: root,
    db: { name: v.d, server_version: v.v, size_bytes: Number(v.s), other_databases: others, tables: names.length, rows_total: total, table_counts: counts, migrations: mig.c, latest_migration: mig.m, writes_total: Object.values(writes).reduce((a, b) => a + b, 0) },
    registered_files: { count: stored.length, ...reg },
    files_report: { exit: fr.status, counts: frCounts },
    volume: vol ? { files: vol.files, dirs: vol.dirs, symlinks: vol.symlinks, other: vol.other, bytes: vol.bytes, tree_sha256: vol.tree_sha256, not_registered: unregistered } : null,
    disk: { volume_avail_bytes: avail(root), tmp_avail_bytes: tmpAvail, staging_needed_bytes: 2 * need + 200e6 },
  };
  inv.capacity_ok = tmpAvail !== null && tmpAvail >= inv.disk.staging_needed_bytes;
  inv.files_ok = reg.missing === 0 && reg.damaged === 0;
  fs.writeFileSync(out, JSON.stringify({ ...inv, _writes: writes }), { mode: 0o600 });
  say(`Database: PostgreSQL ${v.v}, ${mb(v.s)}, ${names.length} tables, ${total} rows, ${mig.c} migrations (latest ${mig.m}).`);
  say(`Other databases on this server (NOT in the archive): ${others.length ? others.map((o) => `${o.name} ${mb(o.size_bytes)}`).join(', ') : 'none'}.`);
  say(`Registered files: ${stored.length} (${mb(reg.bytes)}): ${reg.ok} intact, ${reg.missing} missing, ${reg.damaged} damaged. files-report exit ${fr.status}.`);
  if (vol) say(`Volume ${root}: ${vol.files} files, ${vol.dirs} folders, ${mb(vol.bytes)}; ${unregistered} file(s) not registered in stored_files (kept by the raw volume copy).`);
  say(`Free space: /tmp ${tmpAvail === null ? '?' : mb(tmpAvail)} (needed ${mb(inv.disk.staging_needed_bytes)}), volume ${mb(inv.disk.volume_avail_bytes ?? 0)}.`);
  say(`INVENTORY_JSON ${JSON.stringify(inv)}`);
  if (!inv.capacity_ok) { say('STOP: not enough free space in /tmp for the staging copy.'); process.exit(4); }
  if (!inv.files_ok) { say('STOP: registered files are missing or damaged: the app backup would refuse. Nothing was changed; send this output.'); process.exit(5); }
}

async function volume(stage, folder, out) {
  const { offsiteFromEnv } = await import(B + 'offsite.js');
  const target = offsiteFromEnv(); if (!target || target.kind !== 's3') throw new Error('off-site S3 settings are missing');
  if (!E.BACKUP_PASSPHRASE) throw new Error('BACKUP_PASSPHRASE is missing');
  const root = path.resolve(E.VOLUME_ROOT); const before = await tree(root);
  const dir = path.join(stage, folder); await fsp.mkdir(dir, { recursive: true, mode: 0o700 });
  const enc = path.join(dir, 'volume.tar.enc');
  const salt = crypto.randomBytes(16); const iv = crypto.randomBytes(12); const kdf = { name: 'scrypt', N: 32768, r: 8, p: 1, salt: salt.toString('hex') };
  const key = crypto.scryptSync(E.BACKUP_PASSPHRASE, salt, 32, { N: kdf.N, r: kdf.r, p: kdf.p, maxmem: 128 * 1024 * 1024 });
  const header = Buffer.concat([Buffer.from('NXVOL1\n'), salt, iv]);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv); cipher.setAAD(header);
  fs.writeFileSync(enc, header, { mode: 0o600 });
  const th = crypto.createHash('sha256'); let tarBytes = 0;
  const tap = new Transform({ transform(ch, _e, cb) { th.update(ch); tarBytes += ch.length; cb(null, ch); } });
  const tar = spawn('tar', ['--numeric-owner', '--sort=name', '-C', root, '-cf', '-', '.'], { stdio: ['ignore', 'pipe', 'pipe'] });
  let tarErr = ''; tar.stderr.on('data', (d) => { tarErr += d; });
  const tarExit = new Promise((res) => tar.on('close', res));
  await pipeline(tar.stdout, tap, cipher, fs.createWriteStream(enc, { flags: 'a' }));
  const code = await tarExit; if (code !== 0) throw new Error(`tar exit ${code}: ${tarErr.slice(0, 300)}`);
  fs.appendFileSync(enc, cipher.getAuthTag());
  const after = await tree(root);
  if (after.tree_sha256 !== before.tree_sha256) throw new Error('the volume changed while it was being copied: pause all writes and run again');
  const meta = { format: 'nexus-volume-1', label: E.LABEL, created_at: new Date().toISOString(), root, files: before.files, dirs: before.dirs, symlinks: before.symlinks, other: before.other, bytes: before.bytes,
    tree_sha256: before.tree_sha256, tar_bytes: tarBytes, tar_sha256: th.digest('hex'), enc_bytes: fs.statSync(enc).size, enc_sha256: await sha256Of(enc), cipher: 'aes-256-gcm', kdf, key_label: E.BACKUP_KEY_LABEL || null };
  fs.writeFileSync(path.join(dir, 'volume.json'), JSON.stringify(meta, null, 2), { mode: 0o600 });
  for (const f of ['volume.tar.enc', 'volume.json']) {
    const p = path.join(dir, f); const sha = await sha256Of(p); const bytes = fs.statSync(p).size;
    if (await target.head(`${folder}/${f}`)) throw new Error(`${folder}/${f} already exists off-site: never overwritten`);
    await target.put(`${folder}/${f}`, p, sha);
    const h = await target.head(`${folder}/${f}`);
    if (!h || h.bytes !== bytes || (h.sha256 !== null && h.sha256 !== sha)) throw new Error(`${f} differs after upload`);
  }
  await fsp.rm(dir, { recursive: true, force: true });
  fs.writeFileSync(out, JSON.stringify({ folder, ...meta }), { mode: 0o600 });
  say(`Volume copy verified off-site: ${folder}, ${meta.files} files, ${mb(meta.bytes)} (encrypted ${mb(meta.enc_bytes)}).`);
}

async function scope(out, buckets) {
  const req = createRequire('/app/server/package.json');
  const { S3Client, HeadBucketCommand } = req('@aws-sdk/client-s3');
  const s3 = new S3Client({ region: 'auto', endpoint: E.OFFSITE_S3_ENDPOINT, forcePathStyle: true, maxAttempts: 1,
    credentials: { accessKeyId: E.OFFSITE_S3_ACCESS_KEY_ID, secretAccessKey: E.OFFSITE_S3_SECRET_ACCESS_KEY } });
  const r = {};
  for (const b of buckets) {
    try { await s3.send(new HeadBucketCommand({ Bucket: b })); r[b] = 'ALLOWED'; }
    catch (e) { const s = e?.$metadata?.httpStatusCode; r[b] = s === 403 ? 'denied' : s === 404 ? 'absent' : `error ${s ?? e.name}`; }
  }
  fs.writeFileSync(out, JSON.stringify(r)); say(`Write key on other buckets: ${JSON.stringify(r)}`);
}

function result(work, b, vexit) {
  const rd = (f) => { try { return JSON.parse(fs.readFileSync(path.join(work, f), 'utf8')); } catch { return null; } };
  const pre = rd('pre.json'); const post = rd('post.json'); const vol = rd('volume.json'); const sc = rd('scope.json');
  const bo = fs.existsSync(path.join(work, 'backup.out')) ? fs.readFileSync(path.join(work, 'backup.out'), 'utf8') : '';
  const folder = (bo.match(/Backup saved: (fleetora-backup-[\w-]+)/) || [])[1] || null;
  const off = bo.match(/Off-site copy verified \(s3\): (\d+) objects, (\d+) bytes/);
  const tableChanges = {}; const statChanges = {};
  if (pre && post) {
    for (const t of new Set([...Object.keys(pre.db.table_counts), ...Object.keys(post.db.table_counts)])) {
      const d = (post.db.table_counts[t] ?? 0) - (pre.db.table_counts[t] ?? 0); if (d) tableChanges[t] = d;
    }
    for (const t of Object.keys(post._writes || {})) { const d = post._writes[t] - (pre._writes?.[t] ?? 0); if (d && t !== 'backup_runs') statChanges[t] = d; }
  }
  const onlyOwnRow = Object.keys(tableChanges).every((t) => t === 'backup_runs') && (tableChanges.backup_runs ?? 0) <= 1;
  const volumeSame = Boolean(pre?.volume && post?.volume && pre.volume.tree_sha256 === post.volume.tree_sha256);
  const quiet = onlyOwnRow && Object.keys(statChanges).length === 0 && volumeSame;
  const scopeOk = sc ? Object.values(sc).every((x) => x !== 'ALLOWED') : null;
  const r = {
    label: E.LABEL, bucket: E.OFFSITE_S3_BUCKET, prefix: E.OFFSITE_S3_PREFIX, key_label: E.BACKUP_KEY_LABEL,
    app_backup: { exit: b, folder, objects: off ? Number(off[1]) : null, bytes: off ? Number(off[2]) : null, staging_removed: /Local staging copy removed/.test(bo) },
    volume: vol ? { exit: vexit, folder: vol.folder, files: vol.files, bytes: vol.bytes, tree_sha256: vol.tree_sha256, enc_sha256: vol.enc_sha256 } : { exit: vexit },
    source: pre ? { db_name: pre.db.name, other_databases: pre.db.other_databases, db_size_bytes: pre.db.size_bytes, tables: pre.db.tables, rows_total: pre.db.rows_total, migrations: pre.db.migrations, latest_migration: pre.db.latest_migration,
      registered_files: pre.registered_files.count, volume_files: pre.volume?.files ?? null, volume_bytes: pre.volume?.bytes ?? null, volume_tree_sha256: pre.volume?.tree_sha256 ?? null, table_counts: pre.db.table_counts } : null,
    quiet_window: { ok: quiet, table_changes: tableChanges, other_write_counters: statChanges, volume_unchanged: volumeSame },
    write_key_other_buckets: sc, write_key_scope_ok: scopeOk,
  };
  r.ok = b === 0 && vexit === 0 && Boolean(folder) && quiet;
  fs.writeFileSync(path.join(work, 'archive-result.json'), JSON.stringify(r), { mode: 0o600 });
  say(`ARCHIVE_RESULT ${JSON.stringify(r)}`);
  say(r.ok ? `ARCHIVED: ${r.prefix} in ${r.bucket}. Next: run verify-archive.sh in WSL with this prefix.`
    : `NOT COMPLETE: ${r.prefix} is NOT the archive (verify-archive.sh will refuse it). No old data was deleted; the only database change is the app's backup_runs row. Fix the cause shown above and run again (a new prefix is used). Send this output: it holds no secret.`);
  return r.ok ? 0 : 1;
}

async function publish(file) {
  // The run's result (counts and checksums only) is stored next to the archive so the isolated restore
  // compares itself with the source inventory without copy-paste; the owner also keeps the printed line.
  const { offsiteFromEnv } = await import(B + 'offsite.js');
  const target = offsiteFromEnv(); const sha = await sha256Of(file); const bytes = fs.statSync(file).size;
  await target.put('ARCHIVE_RESULT.json', file, sha);
  const h = await target.head('ARCHIVE_RESULT.json');
  if (!h || h.bytes !== bytes || (h.sha256 !== null && h.sha256 !== sha)) throw new Error('ARCHIVE_RESULT.json differs after upload');
  say('Result stored next to the archive: ARCHIVE_RESULT.json');
}

const [cmd, ...a] = process.argv.slice(2);
try {
  if (cmd === 'inventory') await inventory(a[0]);
  else if (cmd === 'volume') await volume(a[0], a[1], a[2]);
  else if (cmd === 'scope') await scope(a[0], a.slice(1));
  else if (cmd === 'result') process.exitCode = result(a[0], Number(a[1]), Number(a[2]));
  else if (cmd === 'publish') await publish(a[0]);
  else throw new Error(`unknown step ${cmd}`);
} catch (e) { process.stderr.write(`FAILED (${cmd}): ${e.message}\n`); process.exit(1); }
JS

if [ "$MODE" = inventory ]; then
  node "$JS" inventory "$WORK/inventory-$(date -u +%Y%m%dT%H%M%SZ).json"; exit $?
fi

ENDPOINT="${3:-}"; BUCKET="${4:-fleetora-archive}"
if ! [[ "$ENDPOINT" =~ ^https://[0-9a-f]{32}(\.eu|\.fedramp)?\.r2\.cloudflarestorage\.com/?$ ]] && [ "${NEXUS_TEST_ENDPOINT:-}" != 1 ]; then
  echo "STOP: the endpoint must be https://<32-hex account id>.r2.cloudflarestorage.com" >&2; exit 64
fi
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"; PREFIX="$LABEL/$STAMP/"
rm -rf "$WORK/pre.json" "$WORK/post.json" "$WORK/volume.json" "$WORK/scope.json" "$WORK/backup.out" "$WORK/archive-result.json" "$STAGE"
echo "== 1/6 inventory BEFORE (read-only)"
node "$JS" inventory "$WORK/pre.json" || { rc=$?; echo "Nothing was archived and nothing was changed."; exit "$rc"; }
echo "== 2/6 secrets: typed here, hidden, kept only in this shell, never written"
ask() { local v; read -rsp "$2 (hidden): " v || { echo; echo "No input: run this in an interactive terminal." >&2; exit 2; }; echo
        [ -n "$v" ] || { echo "Empty value: stopped." >&2; exit 2; }; printf -v "$1" '%s' "$v"; export "${1?}"; }
cleanup() { unset OFFSITE_S3_ACCESS_KEY_ID OFFSITE_S3_SECRET_ACCESS_KEY BACKUP_PASSPHRASE NEXUS_P2; rm -rf "$STAGE"; }
trap cleanup EXIT
ask OFFSITE_S3_ACCESS_KEY_ID "R2 WRITE key for $BUCKET: Access Key ID"
ask OFFSITE_S3_SECRET_ACCESS_KEY "R2 WRITE key for $BUCKET: Secret Access Key"
ask BACKUP_PASSPHRASE "NEW archive passphrase for $LABEL (saved first in your password manager)"
ask NEXUS_P2 "Same passphrase again"
[ "$BACKUP_PASSPHRASE" = "$NEXUS_P2" ] || { echo "The two passphrases differ: stopped, nothing archived." >&2; exit 2; }
unset NEXUS_P2
[ "${#BACKUP_PASSPHRASE}" -ge 20 ] || { echo "Passphrase too short (at least 20 characters): stopped." >&2; exit 2; }
export BACKUP_DIR="$STAGE" BACKUP_KEEP_LOCAL=false BACKUP_OFFSITE_REQUIRED=true OFFSITE_KIND=s3 OFFSITE_S3_ENDPOINT="$ENDPOINT" \
  OFFSITE_S3_REGION=auto OFFSITE_S3_BUCKET="$BUCKET" OFFSITE_S3_PREFIX="$PREFIX" OFFSITE_S3_FORCE_PATH_STYLE=true BACKUP_KEY_LABEL="archive-$LABEL-$STAMP"
echo "== 3/6 application backup (database snapshot + registered files) -> s3://$BUCKET/$PREFIX"
set +e; (cd /app && node server/dist/src/scripts/backup.js) > "$WORK/backup.out" 2>&1; B=$?; set -e
cat "$WORK/backup.out"
case "$B" in 0) ;; 2) echo "backup.js exit 2: problems in the local copy, nothing uploaded.";; 3) echo "backup.js exit 3: the upload FAILED; nothing is removed.";; *) echo "backup.js exit $B: failed.";; esac
V=9
if [ "$B" = 0 ]; then
  echo "== 4/6 raw encrypted copy of the whole volume ($VOLUME_ROOT)"
  set +e; node "$JS" volume "$STAGE" "volume-$STAMP" "$WORK/volume.json"; V=$?; set -e
  echo "== 5/6 write key scope (other buckets must be refused)"
  node "$JS" scope "$WORK/scope.json" mouhim mouhim-client-backups fleetora-client-backups || true
fi
echo "== 6/6 inventory AFTER (read-only) and comparison"
node "$JS" inventory "$WORK/post.json" > /dev/null || true
set +e; node "$JS" result "$WORK" "$B" "$V"; RC=$?; set -e
if [ "$B" = 0 ] && [ -f "$WORK/archive-result.json" ]; then node "$JS" publish "$WORK/archive-result.json" || echo "WARNING: the result file was not uploaded (the archive is not affected); keep the ARCHIVE_RESULT line."; fi
cleanup
exit "$RC"
