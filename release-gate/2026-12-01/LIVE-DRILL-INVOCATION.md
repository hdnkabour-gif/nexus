# Authorized live drills: validated safety delta, exact invocation, missing inputs (2026-12-01)

**Authorization:**
- synthetic live R2 rehearsals;
- **exactly one** real Brevo alert, to the owner's own mailbox;
- no Railway deploy or Apply, no `main` merge, no purchase, no real customer data.

**What is NOT done yet:** the live runs. Every input listed in section 3 is a secret, or must come from the owner's own accounts. No agent reads or exports them (`PROVIDER-PREFLIGHT-20261201.md`).

## 1. Safety delta of PR #36 (`a2d85be`), validated on the final PNEU RC `2437cc2`
Image `local/pneu-rc:2437cc2`: revision label and `/app/REVISION` = `2437cc24cbe241398f299abaa1813c7bc2048009`. Synthetic values only; no provider contacted.

| Check | Result | Evidence |
|---|---|---|
| Guard harness, now including the **pinned bucket** (`BUCKET_EXPECTED` cannot override), **missing owner-confirmed recipient** and **recipient ≠ `BACKUP_NOTIFY_EMAIL`** | **28/28** (25 previous + 3 new): each refuses with exit 2 before any container, no value echoed | `pneu/results/r2-brevo-guards-a2d85be-2437cc2.json` |
| **Proxy clearing:** Docker's client config (`~/.docker/config.json` `proxies`) really injects 8 proxy variables into a plain container (control). A **full mock drill under that injection and a polluted caller environment** (proxies, synthetic `DB_URL`) | Control 8/8 injected. Full drill **39/39** (38 previous + "outside-prefix snapshot is valid"); no proxy visible in the drill containers | `pneu/results/r2-brevo-delta-a2d85be-2437cc2.json`, `pneu/results/r2-brevo-mock-a2d85be-2437cc2.json` |
| **Closed-port protection:** `127.0.0.1:9` occupied | Refused (exit 2) **before any mail test**; nothing left | same delta file |
| **Hard gate:** a leaked proxy reported by the probe (docker test double) | Refused **before database initialization**; **no migration executed**; nothing left | same delta file |

**Empty proxy values are safe here:**
- **Concern:** the delta passes `-e HTTPS_PROXY=` and the others, set to empty. Symfony's `getProxy()` throws on an empty proxy.
- **Why it doesn't apply:** the image loads ext-curl and uses `CurlHttpClient`, which only calls `getProxyUrl()` and hands libcurl `CURLOPT_PROXY=''` (meaning no proxy).
- **Proof:** the 39/39 run, where R2 (moto) and Brevo (mock) requests succeed under the empty values.

**Rent Car parity (new, `rent-car/r2-live-guard.sh`).**
- **The problem:** `2026-11-30/rent-car/prod-pg18.sh` passes `R2_ENV` whole to `docker --env-file`. Explicit `-e` values win, but the file could **add** variables, such as `MIGRATION_DATABASE_URL`, `NODE_TLS_REJECT_UNAUTHORIZED=0` or a proxy, and the bucket was not pinned.
- **What the wrapper adds, without changing the proven script:**
  - authorization phrase, mode 0600, image label and `REPO` commit;
  - the exact 5-variable allowlist, with the bucket pinned to `fleetora-client-backups` and the region `auto`;
  - an R2-shaped endpoint;
  - a sanitized copy as the only `R2_ENV`, removed at exit; and a cleared environment (`env -i`);
  - `GUARD_VALIDATE_ONLY=1` for a safe check of the real file.
- **Tests: 19/19**, synthetic and validate-only (`rent-car/results/r2-live-guard-267c44a.json`). It refuses: `MIGRATION_DATABASE_URL`, `NODE_TLS_REJECT_UNAUTHORIZED`, `DATABASE_URL`, a proxy, a duplicate, a bare line, `export`, quotes, the other app's bucket, a non-`auto` region, a non-R2 endpoint, a missing variable, no authorization, mode 644, the wrong image label and the wrong `REPO` commit. **No drill container created and no sanitized secret file left.**

## 2. Exact invocation (owner's Linux host, native Docker Engine)
**Host requirements:**
- Docker Engine with host networking (on Docker Desktop, host networking must be enabled), `git`, `python3`, `openssl`;
- for Rent Car also: Node 22 + npm, a PostgreSQL **18** client (`psql`), and `python3 -m pip install boto3`.

### 2.1 Checkouts and images (no secret involved)
NEXUS at the commit that holds these files (PR #36 head):
```bash
git clone https://github.com/hdnkabour-gif/nexus.git nexus && git -C nexus checkout --detach <PR-36-HEAD>
```
PNEU at the final RC, with both revision markers:
```bash
git clone https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM.git pneu && git -C pneu checkout --detach 2437cc24cbe241398f299abaa1813c7bc2048009
```
```bash
git -C pneu rev-parse HEAD > pneu/REVISION && docker build --label org.opencontainers.image.revision=2437cc24cbe241398f299abaa1813c7bc2048009 -t local/pneu-rc:2437cc2 pneu
```
Rent Car at the final RC:
```bash
git clone https://github.com/hdnkabour-gif/rent-car-app.git rent && git -C rent checkout --detach 267c44a801f50b5999d8872a1f0a4fe6efe5f63c
```
```bash
(cd rent && npm ci) && docker build --label org.opencontainers.image.revision=267c44a801f50b5999d8872a1f0a4fe6efe5f63c -t local/rentcar-rc:267c44a rent
```

### 2.2 Secret files: created empty with mode 600, filled in an editor (never on a command line)
```bash
install -m 600 /dev/null ~/pneu-drill.env && install -m 600 /dev/null ~/rent-r2.env
```
`~/pneu-drill.env` holds exactly these 12 lines (`NAME=value`, no quotes, no `export`):
```
BACKUP_S3_ENDPOINT=https://<ACCOUNT_ID>.r2.cloudflarestorage.com
BACKUP_S3_REGION=auto
BACKUP_S3_BUCKET=mouhim-client-backups
BACKUP_S3_KEY=<R2 access key id, Object Read & Write on mouhim-client-backups only>
BACKUP_S3_SECRET=<its secret>
BACKUP_S3_PATH_STYLE=true
BACKUP_ARCHIVE_PASSWORD=<drill-only, see below>
MAIL_MAILER=brevo
BREVO_API_KEY=<Brevo REST API key (xkeysib-…), NOT the MCP key>
MAIL_FROM_ADDRESS=<the active verified Brevo sender>
MAIL_FROM_NAME=PNEU MOUHIM
BACKUP_NOTIFY_EMAIL=<the owner's mailbox>
```
The drill-only archive password can be appended without ever showing it:
```bash
sed -i '/^BACKUP_ARCHIVE_PASSWORD=/d' ~/pneu-drill.env && printf 'BACKUP_ARCHIVE_PASSWORD=%s\n' "$(openssl rand -hex 24)" >> ~/pneu-drill.env
```
`~/rent-r2.env` holds exactly these 5 lines:
```
OFFSITE_S3_ENDPOINT=https://<ACCOUNT_ID>.r2.cloudflarestorage.com
OFFSITE_S3_BUCKET=fleetora-client-backups
OFFSITE_S3_ACCESS_KEY_ID=<R2 access key id, Object Read & Write on fleetora-client-backups only>
OFFSITE_S3_SECRET_ACCESS_KEY=<its secret>
OFFSITE_S3_REGION=auto
```

### 2.3 PNEU: R2 round trip + exactly ONE real alert e-mail
```bash
cd nexus/release-gate/2026-12-01/pneu && MODE=live IMG=local/pneu-rc:2437cc2 EXPECTED_SHA=2437cc24cbe241398f299abaa1813c7bc2048009 ENV_FILE=$HOME/pneu-drill.env LIVE_EXPECTED_RECIPIENT='<the owner mailbox, identical to BACKUP_NOTIFY_EMAIL>' LIVE_AUTHORIZATION=R2-UPLOAD-AND-ONE-ALERT-EMAIL ./r2-roundtrip-brevo.sh ~/pneu-live-result.json
```
**Fail-closed order:**
1. configuration;
2. database identity;
3. proxy probe;
4. gate;
5. backup to `drill-<run>/`;
6. archive check;
7. gate;
8. restore and compare;
9. mail mocks (closed-port check first);
10. gate;
11. **the one real e-mail**.

A failure at any step stops everything after it. The overall status ends as `BLOCKED_PENDING_RECEIPT`. Then:
- confirm in the mailbox that the e-mail whose subject contains the printed `PNEU-DRILL-…` token arrived;
- note the time and the provider message id;
- record that confirmation in NEXUS.

### 2.4 Rent Car: R2 section 8 (backup to R2, download, restore into a separate PostgreSQL 18). No e-mail
First, a safe check of the real file (no container, no R2 call):
```bash
cd nexus/release-gate/2026-12-01/rent-car && GUARD_VALIDATE_ONLY=1 LIVE_AUTHORIZATION=RENT-R2-SYNTHETIC-DRILL R2_ENV_OWNER=$HOME/rent-r2.env EXPECTED_SHA=267c44a801f50b5999d8872a1f0a4fe6efe5f63c IMG=local/rentcar-rc:267c44a REPO=$HOME/rent ./r2-live-guard.sh
```
Then the live run (same command without `GUARD_VALIDATE_ONLY`):
```bash
cd nexus/release-gate/2026-12-01/rent-car && LIVE_AUTHORIZATION=RENT-R2-SYNTHETIC-DRILL R2_ENV_OWNER=$HOME/rent-r2.env EXPECTED_SHA=267c44a801f50b5999d8872a1f0a4fe6efe5f63c IMG=local/rentcar-rc:267c44a REPO=$HOME/rent ./r2-live-guard.sh ~/rent-r2-live-result.json
```

### 2.5 Afterwards
Remove the two secret files:
```bash
shred -u ~/pneu-drill.env ~/rent-r2.env
```
**Left in the buckets:** one encrypted synthetic archive per drill, under `drill-<run>/`. Remove them only with the owner. **Delete or expire** any R2 key created only for the drill.

## 3. Missing local inputs (exactly)
| Input | Where it comes from | Note |
|---|---|---|
| `<ACCOUNT_ID>` (R2 endpoint) | Cloudflare dashboard → R2 → Overview → S3 API | Not a secret. The Cloudflare token in this session is invalid, so it could not be read here |
| R2 access key id + secret for **`mouhim-client-backups`** | Cloudflare → R2 → Manage API tokens: Object Read & Write, **that bucket only** | The application's key, as configured for PNEU-Client-Web. Agents must not export Railway values |
| R2 access key id + secret for **`fleetora-client-backups`** | Same, **that bucket only** | The application's key for Rent-Client-App |
| `BREVO_API_KEY` | Brevo → SMTP & API → API keys: a **standard REST key `xkeysib-…`** | The key listed earlier looked like an **MCP** key; that is not valid for the app. If so, create a REST key and also put it in `BREVO_API_KEY` on PNEU-Client-Web (variable only, **no Deploy**) |
| `MAIL_FROM_ADDRESS` | The active verified Brevo sender | Free-address senders may be rewritten by Brevo |
| `BACKUP_NOTIFY_EMAIL` = `LIVE_EXPECTED_RECIPIENT` | The owner's mailbox | The drill refuses if the two differ |
| Host tools | §2 | Rent Car needs `psql` 18, Node 22 and boto3 on the host |

**Status:**
- **PNEU real mail and R2 application path:** BLOCKED until the run in §2.3 and the owner's receipt confirmation.
- **Rent Car R2 application path:** BLOCKED until the run in §2.4.
- Cost: the 356 bytes from the preflight plus two small drill archives; free-tier headroom was not independently confirmed.
