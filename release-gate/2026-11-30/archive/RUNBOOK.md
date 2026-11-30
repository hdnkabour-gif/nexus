# Old Rent Car data archive: owner runbook (old demo + OCR TEST)

**Status: PREPARED, NOT EXECUTED.** The owner runs every 🔒 step; nothing here has touched Railway or R2.
The scripts were rehearsed **17/17** on synthetic data with tools built at the old commit `781ab81` (see
the [Appendix](#appendix-rehearsal-evidence)).

**Pinned scripts** (commit `fe2e13f187d8b1c23aebf4974184db13ffa01a1a`, public repository):

| File | Runs in | SHA-256 |
|---|---|---|
| `old-env-archive.sh` | the old app service, through `railway ssh` | `85987aede84c24325f8333a3c9726a808589342c48f62fec0010f84b2a037511` |
| `verify-archive.sh` | WSL Ubuntu, with Docker Desktop | `4328aa269ed78ad81c2bdc7e0333d289345f3ecc14094f2c1533e8a1ffcaaa1d` |

Terminals used below:
- 🟦 **PowerShell** on Windows;
- 🟩 **SSH shell**: the Linux shell that `railway ssh` opens inside the old service;
- 🟧 **WSL Ubuntu**.

## 0. What this does and does not do
**Does:**
- **Read-only inventory:**
  - database size, exact row counts and other databases on the server;
  - every registered file checked against its SHA-256;
  - volume file count, size and SHA-256 tree digest;
  - free space.
- **Two encrypted archives per environment** in the R2 bucket `fleetora-archive`:
  1. the app's own backup: a consistent `pg_dump` snapshot plus every registered file, verified object by object;
  2. a raw copy of the **whole** volume, including files the app does not register (AES-256-GCM, scrypt key).
- **Proof that nothing was written during the window.**
- **Isolated restore check:** on your PC, into a throwaway PostgreSQL 18 with no open port.

**Does not:**
- change any service, variable, volume, deployment or plan;
- stop or redeploy anything;
- open a database port;
- delete anything;
- buy anything.

**The only change in each old environment:**
- one row in `backup_runs`, the app's own record of a backup run;
- a temporary folder `/tmp/nexus-archive` in the running container. It holds counts only, no secret, and disappears at the next restart.

**Secrets** (R2 keys, passphrases):
- typed only at hidden prompts in your own terminal;
- never on a command line, in shell history, in a file, in GitHub or in chat.

**Cost:**
- R2's free tier covers 10 GB-month, and these archives total about 0.4 GB, with no egress fees;
- no Railway change, no Hobby upgrade, no Railway volume backup.

## 1. Exact targets (read-only discovery, 2026-11-30)
| Label | Project | Environment | App service (SSH target) | Volume | Database service | Tool commit |
|---|---|---|---|---|---|---|
| `old-demo` | lucid-playfulness `8cb69dd8-2bca-41d6-9760-2a5fda1d8de8` | production `50ee0d5b-fd0c-4f9b-a209-d083b9e1c9d4` | rent-car-app `b9f4e6a5-cd80-4707-9efd-47f809894f9f` (build `781ab81`) | rent-car-app-volume `c1d8e8dd-…` at `/data` (87 MB), `STORAGE_DIR=/data/files` | Postgres `217873f1-…` (`postgres-ssl:18`, volume 188 MB) | `781ab81` |
| `ocr-test` | Fleetora OCR Staging `5985f4ff-7d6d-4c7b-954a-d773d166ae50` | staging `e1eff892-e265-46b2-8f96-061373cddc46` | fleetora-ocr-app `f987df3a-973b-4f0a-b8ca-40fdc84f4018` (build `3a2b28b`) | fleetora-staging-uploads `afa4093f-…` at `/data` (32 MB), `STORAGE_DIR=/data` | Postgres `a9c5d4b2-…` (`postgres-ssl:18`, volume 169 MB) | `3a2b28b` |

- **Databases are never contacted directly.** The app service reaches its database over Railway's private network, using its own `DATABASE_URL`.
- **The script checks the target itself.** It compares the shell's `RAILWAY_SERVICE_ID` and `RAILWAY_ENVIRONMENT_ID` with this table and stops (exit 65) on any other service, including the new `Rent-Client-*` services.
- **Same tooling in both builds.** `781ab81` and `3a2b28b` differ only in 7 web-interface files; the server, migrations, lockfile and Dockerfile are identical.
- **Leave the staged patch alone.** The `lucid-playfulness / production` environment also holds the **unapplied staged patch** for the new `Rent-Client-*` services. Do **not** click Deploy or Apply in the dashboard. `railway ssh` only opens a shell in the running deployment; it never applies staged changes.
- **Baseline for the after-check.** A read-only Railway baseline was taken before any step: `results/railway-baseline-20261130.json`. It holds deployments, start commands, volume sizes, the hash of variable names (no values) and staged-change status. Claude compares against it after your run.

## 2. Once, before you start 🔒
### 2.1 R2 (Cloudflare dashboard)
You have already created bucket `fleetora-archive` and two keys. They must be scoped as follows:

| Key | Permission | Buckets | Used in |
|---|---|---|---|
| WRITE | Object Read & Write | **only** `fleetora-archive` | step 5 (SSH shell) |
| READ | Object Read only | **only** `fleetora-archive` | step 6 (WSL) |

- **Endpoint (not secret):** R2 → Overview → S3 API → `https://<ACCOUNT_ID>.r2.cloudflarestorage.com`. Use `.eu.` if the bucket has an EU jurisdiction.
- **Both scopes are checked by the scripts.**
  - The WRITE key must be refused on `mouhim`, `mouhim-client-backups` and `fleetora-client-backups` (step 5).
  - The READ key must be refused a test write (step 6).

### 2.2 Passphrases
- Create **two new archive passphrases** in your password manager, one for `old-demo` and one for `ocr-test`. Use at least 20 random characters (32+ recommended).
- **Save them BEFORE use.** Without its passphrase, an archive cannot be opened by anyone.

### 2.3 🟦 PowerShell: Railway CLI and SSH key
Check Node.js (if it is missing: `winget install OpenJS.NodeJS.LTS`, then open a new PowerShell):
```powershell
node --version
```
Install the Railway CLI (same version as used for the preparation):
```powershell
npm install -g @railway/cli@5.77.1
```
```powershell
railway --version
```
Log in (opens the browser):
```powershell
railway login
```
Check the OpenSSH client (built into Windows 10/11):
```powershell
ssh -V
```
Create an SSH key if you have none. Press Enter for the default path and give the key its own passphrase. If it asks to overwrite an existing key, answer `n` and reuse the existing one.
```powershell
ssh-keygen -t ed25519 -C "railway-archive"
```
Register the key on **your** Railway account and choose it when asked:
```powershell
railway ssh keys add
```
```powershell
railway ssh keys list
```

### 2.4 🟧 WSL Ubuntu: Docker
- **Docker Desktop:** running, with Settings → Resources → WSL integration → Ubuntu **on**. Docker Desktop is free for personal use and for small businesses (under 250 employees and under $10M revenue).
- **Disk:** about 5 GB free in WSL for the images.

```bash
docker info --format '{{.ServerVersion}}'
```

## 3. Read-only inventory 🔒 (each environment; changes nothing)
🟦 PowerShell, connect to the **old demo** app service:
```powershell
railway ssh -p 8cb69dd8-2bca-41d6-9760-2a5fda1d8de8 -e 50ee0d5b-fd0c-4f9b-a209-d083b9e1c9d4 -s b9f4e6a5-cd80-4707-9efd-47f809894f9f
```
🟩 SSH shell, fetch the pinned script:
```bash
curl -fsSLo /tmp/old-env-archive.sh https://raw.githubusercontent.com/hdnkabour-gif/nexus/fe2e13f187d8b1c23aebf4974184db13ffa01a1a/release-gate/2026-11-30/archive/old-env-archive.sh
```
Check its fingerprint. It must print `/tmp/old-env-archive.sh: OK`; otherwise **stop**.
```bash
echo "85987aede84c24325f8333a3c9726a808589342c48f62fec0010f84b2a037511  /tmp/old-env-archive.sh" | sha256sum -c -
```
Run the inventory:
```bash
bash /tmp/old-env-archive.sh inventory old-demo
```
Expected, in order:
1. `Target confirmed: old-demo = project 'lucid-playfulness' / environment 'production' / service 'rent-car-app' …`;
2. one line each for the database, other databases, registered files, the volume and free space;
3. `INVENTORY_JSON {…}`.

Copy the whole output into NEXUS #25 (or this chat). It holds counts and checksums only. Then:
```bash
exit
```
Repeat for **OCR TEST**.

🟦 PowerShell:
```powershell
railway ssh -p 5985f4ff-7d6d-4c7b-954a-d773d166ae50 -e e1eff892-e265-46b2-8f96-061373cddc46 -s f987df3a-973b-4f0a-b8ca-40fdc84f4018
```
🟩 SSH shell: the same `curl` and `sha256sum -c` commands as above, then:
```bash
bash /tmp/old-env-archive.sh inventory ocr-test
```

**Stop and send the output if:**
- exit 65: wrong service or label;
- exit 4: not enough room in `/tmp`;
- exit 5: registered files are missing or damaged. Do **not** run any repair;
- "Other databases" lists anything besides `postgres` (about 8 MB, empty). That database is **not** in the archive and needs a decision first.

## 4. Quiet window 🔒
- **No one uses the environment during step 5** (about 5 minutes each):
  - old demo: simply do not use it;
  - OCR TEST: no QA run.
- **No service is stopped or paused**, since that would be a Railway change.
- **The script proves quietness itself.** It compares the inventory before and after. Only the app's own `backup_runs` row may change. A copy taken during writes is reported NOT COMPLETE, and step 6 refuses it.

## 5. Archive 🔒 (one environment at a time)
🟦 PowerShell: connect as in step 3 (old demo first).

🟩 SSH shell: `curl` + `sha256sum -c` as in step 3 (only if `/tmp/old-env-archive.sh` is gone), then:
```bash
bash /tmp/old-env-archive.sh archive old-demo https://<ACCOUNT_ID>.r2.cloudflarestorage.com
```
After the BEFORE inventory, it asks **4 hidden inputs**:
1. the WRITE key Access Key ID;
2. the WRITE key Secret Access Key;
3. the **old-demo** passphrase;
4. the same passphrase again.

Paste each from your password manager (Ctrl+Shift+V or right-click in Windows Terminal), then press Enter. **Nothing is displayed; that is normal.**

Expected:
1. `Backup saved: fleetora-backup-…`;
2. `Off-site copy verified (s3): N objects…`;
3. `Local staging copy removed…`;
4. `Volume copy verified off-site: volume-…`;
5. `Write key on other buckets: {"mouhim":"denied",…}`;
6. `ARCHIVE_RESULT {…}`;
7. **`ARCHIVED: old-demo/<STAMP>/ in fleetora-archive`.**

Note the prefix `old-demo/<STAMP>/`, copy the output to NEXUS #25, then `exit`. Repeat with the OCR TEST connection and the **ocr-test** passphrase:
```bash
bash /tmp/old-env-archive.sh archive ocr-test https://<ACCOUNT_ID>.r2.cloudflarestorage.com
```
**What if:**
- **`NOT COMPLETE`:** follow the message. That prefix is **not** the archive, and step 6 refuses it. Run again later; every run gets a new prefix, and nothing old is deleted.
- **`Write key on other buckets`** shows `ALLOWED`: the WRITE key is too broad. Restrict it in Cloudflare, then send the output.
- **The SSH connection drops mid-run:** reconnect and run `archive` again (a new prefix).
- **Optional tidy-up** after the run (our own temporary files only):
  ```bash
  rm -rf /tmp/nexus-archive /tmp/old-env-archive.sh
  ```

## 6. Isolated restore check 🔒 (on your PC; no access to Railway)
🟧 WSL Ubuntu, fetch the pinned script into a new folder:
```bash
mkdir -p ~/nexus-archive && cd ~/nexus-archive
```
```bash
curl -fsSLo verify-archive.sh https://raw.githubusercontent.com/hdnkabour-gif/nexus/fe2e13f187d8b1c23aebf4974184db13ffa01a1a/release-gate/2026-11-30/archive/verify-archive.sh
```
It must print `verify-archive.sh: OK`; otherwise **stop**.
```bash
echo "4328aa269ed78ad81c2bdc7e0333d289345f3ecc14094f2c1533e8a1ffcaaa1d  verify-archive.sh" | sha256sum -c -
```
```bash
chmod +x verify-archive.sh
```
Old demo (use the exact prefix that step 5 printed):
```bash
./verify-archive.sh https://<ACCOUNT_ID>.r2.cloudflarestorage.com fleetora-archive old-demo/<STAMP>/ 781ab81
```
OCR TEST:
```bash
./verify-archive.sh https://<ACCOUNT_ID>.r2.cloudflarestorage.com fleetora-archive ocr-test/<STAMP>/ 3a2b28b
```
- **Hidden prompts:** the READ key ID, the READ key secret, and the passphrase **of that environment**.
- **The first run of each command builds the restore tools** (5–15 minutes, depending on the connection).

Expected:
- `RESTORE CHECK PASSED for …/ (matches the source inventory).`;
- **no** `WARNING` line.

Copy the `RESULT_JSON` line (counts and checksums only) to NEXUS #25. The containers, network and restored copy are destroyed automatically at the end.

**What if:**
- `Docker is not reachable`: start Docker Desktop and enable WSL integration.
- `RESTORE CHECK NOT PASSED`: send the `RESULT_JSON` line.
- `WARNING: the read key is not proven read-only`: fix that key in Cloudflare, then run the check again.

## 7. What a PASSED result proves
| Check | Proof |
|---|---|
| Right target | `Target confirmed` with the exact service and environment IDs from section 1 |
| Consistent | Database: one `pg_dump` snapshot. Volume tree identical before and after the copy. Before/after inventory: only `backup_runs` +1 |
| Complete | Restored row counts = the source counts, table by table. Registered files restored = the source count. Volume: same files, bytes and SHA-256 tree. Other databases listed |
| Intact | Every object's SHA-256 = its upload checksum. The app's completion marker matches. `verify-backup` passed. The volume tar's SHA-256 matches after decryption |
| Encrypted | A wrong passphrase is refused for both the app backup and the volume copy |
| Isolated | Restore database on a private Docker network, no published port; no Railway access during the check |
| Narrow keys | WRITE key refused on the other buckets; READ key refused a write |

## 8. Who does what
| Step | Owner 🔒 (needs your account or secrets) | Claude (independently, no secrets) |
|---|---|---|
| Targets, IDs, sizes, variable names | – | ✅ done (read-only Railway API, 2026-11-30) |
| Scripts, hashes, rehearsal | – | ✅ done: 17/17 synthetic, hashes checked on the raw URLs |
| R2 keys, passphrases, Railway SSH key | 🔒 | cannot: never handles your secrets |
| Inventory, archive (SSH shell) | 🔒 | cannot: no SSH access to your account |
| Restore check (WSL) | 🔒 | cannot: no R2 key |
| Compare the outputs, record in NEXUS #25 and the documents | send the 3 outputs | ✅ after you send them |
| Confirm nothing changed in Railway (services, variables, volumes, deployments) | – | ✅ read-only API check after your run |
| Decommission the old demo | 🔒 explicit written authorization, later, separately | never |

## 9. After both checks pass 🔒
- **Keep everything:** both old environments, their volumes and their databases stay as they are. OCR TEST becomes the TEST copy later (procedure, step 4). The old demo is retired only after your explicit authorization.
- **Store the passphrases and the two prefixes together** in your password manager.
- **Delete the WRITE key** in Cloudflare; it is no longer needed. Keep the READ key, or delete it and create a new one when a restore is needed.
- **Optional:** remove the SSH key from Railway (`railway ssh keys remove`).
- **Prefixes of NOT COMPLETE runs** stay in the bucket (encrypted). They can be removed later, with your approval; never the verified prefixes.

## Appendix: rehearsal evidence
`results/` was produced by `test-archive-e2e.sh`. It used a simulated old service on tools built at `781ab81` by `verify-archive.sh`'s own build steps, a postgres:18 source, and a local S3 stand-in (`moto`).

**The stand-in does not enforce key scopes**, so in the rehearsal:
- the READ-key probe prints the expected WARNING;
- the WRITE-key probe sees the other buckets as absent.

Real R2 decides both in steps 5 and 6.

| Case | Result |
|---|---|
| Wrong label or service; shell without Railway IDs | exit 65, nothing done |
| Shell without service variables | variables loaded from the running app process; inventory OK |
| Old-demo layout (`STORAGE_DIR=/data/files`, 1 unregistered file) | Archive OK, quiet window, only `backup_runs` +1, nothing written on `/data`, no staging left. Restore: 59 tables, rows and files identical to the source; volume tree identical; wrong passphrase refused |
| OCR TEST layout (`STORAGE_DIR=/data`) | Archive OK (staging in `/tmp`, because `/data/...` would be inside `STORAGE_DIR` and refused). Restore matches the source, using `ARCHIVE_RESULT.json` stored with the archive, without copy-paste |
| Writes during the window | NOT COMPLETE (`branches` +4 detected). The restore check refuses that prefix |
| A registered file missing | exit 5 before any secret is asked |
| Leaks | 0 occurrences of any secret in all outputs; no container, network or volume left |
