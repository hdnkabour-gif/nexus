#!/usr/bin/env bash
# Guarded LIVE run of 2026-11-30/rent-car/prod-pg18.sh against the real client bucket (section 8: backup to R2,
# download, restore into a separate PostgreSQL 18). NEXUS #25, 2026-12-01. prod-pg18.sh passes R2_ENV whole to
# `docker --env-file`, so extra lines could ADD variables (MIGRATION_DATABASE_URL, NODE_TLS_REJECT_UNAUTHORIZED,
# a proxy...) and the bucket is not pinned. This wrapper gives the live path the same guards as the PNEU drill:
#   - owner authorization phrase; R2_ENV_OWNER mode 0600; image revision label = EXPECTED_SHA;
#   - exact allowlist: OFFSITE_S3_ENDPOINT (Cloudflare R2), OFFSITE_S3_BUCKET=fleetora-client-backups,
#     OFFSITE_S3_ACCESS_KEY_ID, OFFSITE_S3_SECRET_ACCESS_KEY, OFFSITE_S3_REGION=auto; unknown, duplicate, malformed,
#     bare (inherited), quoted or padded lines refused by name and line number, never by value;
#   - prod-pg18.sh only ever sees a sanitized 0600 copy, and runs with a cleared environment (env -i): only PATH,
#     HOME, DOCKER_HOST and the caller's HTTP(S)_PROXY (needed to reach R2 from some networks) are kept.
# Objects go under drill-<run>/ only (set by prod-pg18.sh). Synthetic data only; nothing is deleted.
# Usage: LIVE_AUTHORIZATION=RENT-R2-SYNTHETIC-DRILL R2_ENV_OWNER=<0600 file> EXPECTED_SHA=<40 hex> \
#        IMG=<rent image> REPO=<rent-car-app checkout at EXPECTED_SHA, npm ci + build done> ./r2-live-guard.sh [result.json]
#   GUARD_VALIDATE_ONLY=1 stops after the checks (no container, no R2 call): use it first on the real file.
set -Eeuo pipefail
refuse() { echo "REFUSED: $*" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"; DRILL="$HERE/../../2026-11-30/rent-car/prod-pg18.sh"
[ "${LIVE_AUTHORIZATION:-}" = RENT-R2-SYNTHETIC-DRILL ] || refuse "LIVE_AUTHORIZATION=RENT-R2-SYNTHETIC-DRILL is required (owner authorization)"
[ -f "${R2_ENV_OWNER:-}" ] || refuse "R2_ENV_OWNER is required"
[ "$(stat -c %a "$R2_ENV_OWNER")" = 600 ] || refuse "R2_ENV_OWNER must be mode 600"
[[ "${EXPECTED_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || refuse "EXPECTED_SHA must be a full 40-hex commit"
[ "$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "${IMG:?}" 2>/dev/null)" = "$EXPECTED_SHA" ] || refuse "the image is not labelled with EXPECTED_SHA"
[ "$(git -C "${REPO:?}" rev-parse HEAD 2>/dev/null)" = "$EXPECTED_SHA" ] || refuse "REPO is not checked out at EXPECTED_SHA"
W="$(mktemp -d)"; chmod 700 "$W"; trap 'rm -rf "$W"' EXIT
python3 - "$R2_ENV_OWNER" "$W/r2.env" > "$W/config.out" <<'PY' || { cat "$W/config.out" >&2; refuse "R2_ENV_OWNER (names and line numbers above; no value printed)"; }
import os, re, sys
src, dst = sys.argv[1:]
ALLOWED = ['OFFSITE_S3_ENDPOINT', 'OFFSITE_S3_BUCKET', 'OFFSITE_S3_ACCESS_KEY_ID', 'OFFSITE_S3_SECRET_ACCESS_KEY', 'OFFSITE_S3_REGION']
errors, env = [], {}
for n, line in enumerate(open(src, encoding='utf-8').read().split('\n'), 1):
    line = line[:-1] if line.endswith('\r') else line
    if line == '' or line.startswith('#'): continue
    m = re.fullmatch(r'([A-Z][A-Z0-9_]*)=(.*)', line)
    if not m: errors.append(f'line {n}: malformed (NAME=value only; no export, no leading space, no bare NAME)'); continue
    k, v = m.groups()
    if k not in ALLOWED: errors.append(f'line {n}: {k} is not allowed (exact list only)'); continue
    if k in env: errors.append(f'line {n}: {k} is duplicated'); continue
    if v != v.strip() or (len(v) >= 2 and v[0] == v[-1] and v[0] in '"\''): errors.append(f'line {n}: {k}: no quotes or surrounding spaces')
    if any(ord(c) < 32 for c in v): errors.append(f'line {n}: {k} contains a control character')
    env[k] = v
for k in ALLOWED:
    if not env.get(k): errors.append(f'{k} is missing or empty')
if env.get('OFFSITE_S3_BUCKET') != 'fleetora-client-backups': errors.append('OFFSITE_S3_BUCKET is not the dedicated client bucket (fleetora-client-backups)')
if env.get('OFFSITE_S3_REGION') != 'auto': errors.append('OFFSITE_S3_REGION must be auto')
if not re.fullmatch(r'https://[0-9a-f]{32}(\.eu)?\.r2\.cloudflarestorage\.com/?', env.get('OFFSITE_S3_ENDPOINT', '')): errors.append('OFFSITE_S3_ENDPOINT is not a Cloudflare R2 endpoint')
if errors: print('\n'.join(errors)); sys.exit(1)
fd = os.open(dst, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, 'w') as f: f.write(''.join(f'{k}={env[k]}\n' for k in ALLOWED))
print('configuration OK')
PY
echo "R2 configuration valid (5 allowed variables, bucket fleetora-client-backups)"
# GUARD_VALIDATE_ONLY=1: stop here (check a real file safely before the live run; also used by the tests).
[ "${GUARD_VALIDATE_ONLY:-}" = 1 ] && exit 0
KEEP=(PATH="$PATH" HOME="$HOME"); for v in DOCKER_HOST HTTPS_PROXY HTTP_PROXY; do [ -n "${!v:-}" ] && KEEP+=("$v=${!v}"); done
echo "running prod-pg18.sh sections 1-8 on the real bucket under drill-<run>/"
# Not exec: the EXIT trap must remove the sanitized copy (it holds the real secret) when the drill ends.
RC=0; env -i "${KEEP[@]}" IMG="$IMG" REPO="$REPO" MOTO=unused-in-r2-mode R2_ENV="$W/r2.env" bash "$DRILL" "${1:-$PWD/rent-r2-live-result.json}" || RC=$?
exit "$RC"
