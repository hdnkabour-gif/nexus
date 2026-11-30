# Archiving and verifying the old data: RENT CAR demo and Fleetora OCR TEST (blocker 6)

**PROCEDURE, not executed.** Every 🔒 step is run by the owner, or with the owner's approval. Nothing is
deleted. No public TCP proxy is opened. No secret is written here.

## What exists (read-only check on 2026-11-30)
| Project / environment | Service | Volume (mount, size) | Railway backups |
|---|---|---|---|
| lucid-playfulness / production | Postgres (old Rent Car demo DB) | `postgres-volume` (`/var/lib/postgresql/data`, 188 MB) | 0 |
| lucid-playfulness / production | rent-car-app `781ab81` | `rent-car-app-volume` (`/data`, 87 MB) | 0 |
| Fleetora OCR Staging / staging | Postgres | `postgres-volume` (169 MB) | 0 |
| Fleetora OCR Staging / staging | fleetora-ocr-app | `fleetora-staging-uploads` (`/data`, 32 MB) | 0 |

(The automated review could not list Railway backups with its own tools. My read of `volumeInstanceBackupList` returned 0 for every volume. The owner should confirm this in the dashboard.)

## Step 1: crash-consistent safety copy (owner, dashboard) 🔒
For each of the 4 volumes: Railway → service → Volumes → **Backups → Create backup** (manual). Do this before any change in these environments. It depends on the plan; storage may cost money, so approve it separately.

A pair of volume snapshots is **not** an application-consistent recovery on its own: the database and the files are taken at different instants. So also do step 2.

## Step 2: application-consistent archive (owner, without a public proxy) 🔒
Use the application's own encrypted backup tool **inside the running service** (it sees `/data` and reaches the database over Railway's private network):
1. `railway ssh --project <project> --environment <env> --service rent-car-app`. Use `fleetora-ocr-app` for OCR TEST.
2. Check that the tool is present: `ls server/dist/src/scripts/backup.js server/dist/src/backup/offsite.js`.
3. Run it with a **new** passphrase kept in the owner's password manager. Type the values interactively; never put them in shell history or a file:
   - `BACKUP_DIR=/data/archive-20261130` and `BACKUP_PASSPHRASE=…`;
   - if `offsite.js` exists: `OFFSITE_KIND=s3`, `OFFSITE_S3_ENDPOINT`, `OFFSITE_S3_BUCKET=fleetora-client-backups`, `OFFSITE_S3_PREFIX=archive/old-demo/` (or `archive/ocr-test/`), plus the scoped key;
   - then `node server/dist/src/scripts/backup.js`, and `node server/dist/src/scripts/verify-backup.js /data/archive-20261130/<folder>`.

   Expected: exit 0 and "verified". The manifest lists the tables, row counts, every file and its SHA-256.
4. Record only these: the folder name, the counts, the manifest SHA-256 and the off-site object count.

## Step 3: restore validation in isolation (any operator, no access to the live environments)
- Download the archive from R2 with a read-only key into a throwaway machine.
- Run `release-gate/2026-11-30/rent-car/prod-pg18.sh`'s isolation pattern: its own `postgres` container with the same major version as the source (16 for the old demo), a label check, no DROP.
- `verify-backup`, then `restore-backup` into the new empty database, with `FLEETORA_RESTORE_TARGET` set to that name.

Expected: the same row counts, the same migrations, and every file checksum identical to the manifest. Destroy the copy afterwards and keep only the counts.

## Step 4: retirement (later, separate approval)
Retire the old environment only after steps 1–3 pass and the owner signs. It is never deleted by an agent.

## Target: exactly two working copies per app
| App | TEST (acceptance, synthetic data) | CLIENT (clean, real data) | To archive, then retire after approval |
|---|---|---|---|
| PNEU | PNEU MOUHIM - STAGING (to realign on `5dae30e`) | new clean environment (Path A + R2) | old `mouhim` environment (archives verified in R2), duplicate staging copies |
| RENT CAR | one TEST environment on the release SHA | new clean `Rent-Client-*` services (staged, not applied) | old demo (lucid-playfulness/production), Fleetora OCR TEST |
