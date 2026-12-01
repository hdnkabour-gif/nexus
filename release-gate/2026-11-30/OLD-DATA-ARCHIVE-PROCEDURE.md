# Archiving and verifying the old data: RENT CAR demo and Fleetora OCR TEST (blocker 6, revised)

**PROCEDURE, not executed.** Every 🔒 step is run by the owner, or with the owner's approval. Nothing is
deleted. No public TCP proxy, and PostgreSQL is never exposed to the internet. No secret goes in a command
line, shell history, file or ticket.

> **Executable form: [`archive/RUNBOOK.md`](archive/RUNBOOK.md)** (scripts pinned at `fe2e13f`, rehearsed 17/17).
> It **supersedes steps 1–3 below**. Differences found while preparing it:
> - **Staging moves to `/tmp`.** In OCR TEST, `STORAGE_DIR=/data`, so the `/data/archive-staging` below would be *inside* `STORAGE_DIR`, and the app refuses that. With `/tmp`, nothing is written on either old volume.
> - **`BACKUP_OFFSITE_REQUIRED` does not exist in the old builds.** There, an upload failure is exit 3, and the staging copy is kept.
> - **The app backup holds only files registered in `stored_files`.** A raw encrypted copy of the **whole** volume is added.
> - **The script refuses any service but the exact old target** (by Railway service and environment IDs).
> - **Quietness is proven** by a before/after inventory: only the app's own `backup_runs` row may change.
> - **Every run gets its own prefix**, `<label>/<UTC stamp>/`.
> - **Other databases on the server are listed.** `pg_dump` takes only the app database.
> - **Step 1 (Railway volume backups) is not used.** It may cost money, and the owner excluded paid resources.

*Revised after RELEASE-REVIEW-20261130-02:*
- `BACKUP_KEEP_LOCAL=false`;
- a dedicated archive bucket and key;
- PostgreSQL 18 (not 16);
- writes paused;
- verification of the **downloaded** copy;
- OCR TEST is kept as the future TEST.

## Facts (read-only checks on 2026-11-30)
| Environment | App build | Database | Volumes (size) | Railway backups |
|---|---|---|---|---|
| lucid-playfulness / production (old demo) | rent-car-app `781ab81` (main) | `postgres-ssl:18` | DB 188 MB, `/data` 87 MB | 0 |
| Fleetora OCR Staging / staging (**future TEST**) | rent-car-app `3a2b28b` (feat/jmr-raster-brand-20261119) | `postgres-ssl:18` | DB 169 MB, `/data` 32 MB | 0 |

- **Tooling:** `backup`, `verify-backup`, `restore-backup`, `offsite` and `backup-drill` are **identical** in both old builds and in the candidate `660386c` (`git diff` shows only the new scheduler). Both images contain `pg_dump` 16 and 18. Both refuse a `BACKUP_DIR` on the same volume as `/data` unless `BACKUP_KEEP_LOCAL=false`.
- **Archive contents ≠ inventory of the volume.** "No file in the archive" is not proof the volume is empty. Step 2 records the source inventory: the file count and total size from `files-report`, or the manifest.

## Step 0: prerequisites 🔒
- A **dedicated archive bucket**, e.g. `fleetora-archive`, private, with **one key scoped to it** (Object Read & Write) for writing the archive. Then a **separate read-only key** for the restore check. Do **not** use the client backup key (`fleetora-client-backups`) for unrelated archives.
- A **new archive passphrase per environment**, stored in the owner's password manager before use.
- **Disk:** an archive is staged temporarily on `/data` before upload and removed after verification. Free space needed ≥ database size (compressed dump) + `/data` size: about 300 MB (old demo) and 220 MB (OCR TEST). Check with `df -h /data` in step 2.
- **Maintenance window:** no business writes while the archive is taken, so the database and the files are consistent. Tell the users; for a demo, simply do not use it during the window.

## Step 1: crash-consistent safety copy (dashboard) 🔒: NOT USED (possible cost; see the runbook)
For each of the 4 volumes: service → Volumes → Backups → **Create backup**. This depends on the plan and may cost money (separate approval). It is a fallback only: the database and the files are captured at different instants.

## Step 2: application-consistent archive inside the running service (no public proxy) 🔒: SUPERSEDED by the runbook, steps 3–5 (the command below would be refused in OCR TEST)
1. `railway ssh --project <project> --environment <env> --service <rent-car-app | fleetora-ocr-app>`.
2. `df -h /data`. Record the source inventory: `node server/dist/src/scripts/files-report.js` (counts and size; no content).
3. Enter the secrets **without echo**, so they stay out of history:
   `read -rs BACKUP_PASSPHRASE; export BACKUP_PASSPHRASE`, and the same for `OFFSITE_S3_ACCESS_KEY_ID` and `OFFSITE_S3_SECRET_ACCESS_KEY`.
4. Run:
   ```
   BACKUP_DIR=/data/archive-staging BACKUP_KEEP_LOCAL=false BACKUP_OFFSITE_REQUIRED=true \
   OFFSITE_KIND=s3 OFFSITE_S3_ENDPOINT=https://<account>.r2.cloudflarestorage.com OFFSITE_S3_REGION=auto \
   OFFSITE_S3_BUCKET=fleetora-archive OFFSITE_S3_PREFIX=<old-demo|ocr-test>/20261130/ OFFSITE_S3_FORCE_PATH_STYLE=true \
   node server/dist/src/scripts/backup.js
   ```
   Expected: `Off-site copy verified (s3): N objects`, then `Local staging copy removed`, then `Verified locally and off-site.` The local staging copy is removed **only after** the off-site copy is verified.
5. `unset BACKUP_PASSPHRASE OFFSITE_S3_ACCESS_KEY_ID OFFSITE_S3_SECRET_ACCESS_KEY` and exit. Record: the folder name, the counts, the object count, and the step 2 inventory.

## Step 3: isolated restore of the DOWNLOADED copy (no access to the live environments): see the runbook, step 6 (`verify-archive.sh`)
On a throwaway machine, with the **read-only** archive key:
- download every object under the prefix (`release-gate/2026-11-30/rent-car/download-offsite.py`);
- run `verify-backup <folder>`;
- run `restore-backup <folder>` into a **new empty PostgreSQL 18** on 127.0.0.1 only, with `FLEETORA_RESTORE_TARGET` set to that name.

Expected: the same row counts, the same migrations, and every file checksum identical to the manifest. The file count must match the step 2 inventory. Destroy the copy afterwards and keep only the counts.

**This exact sequence was rehearsed on 2026-11-30:** `release-gate/2026-11-30/rent-car/prod-pg18.sh`, section 8 (download → verify → restore into a second, separate PostgreSQL 18 → compare). It used the same tooling and the local S3 stand-in; `R2_ENV` points it at real R2.

## Step 4: OCR TEST becomes the TEST copy (after steps 1–3) 🔒
- **Keep** the Fleetora OCR Staging project; do not retire it.
- After its archive is verified, realign `fleetora-ocr-app` on the release SHA (candidate #41 plus #42 once merged into the candidate). Use the CLIENT layout (migration job + runtime role, no web preDeploy) with synthetic data only.
- Keep `FLEETORA_OCR_ENABLED=false` unless the privacy review approves OCR.

## Step 5: old demo retirement (later, separate approval)
Retire the old demo only after its archive passes step 3 and the owner signs. It is never deleted by an agent.

## Target: exactly two working copies per app
| App | TEST (synthetic) | CLIENT (clean) | Archived, then retired after approval |
|---|---|---|---|
| RENT CAR | **Fleetora OCR Staging** (realigned after archive) | `Rent-Client-*` (staged, not applied) | old demo (lucid-playfulness/production) |
| PNEU | PNEU MOUHIM - STAGING (realign on `5dae30e`) | `PNEU-Client-*` (staged, not applied) | old `mouhim` environment (R2 archives verified) |
