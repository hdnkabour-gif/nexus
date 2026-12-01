# Pre-activation report: PNEU #34 `5dae30e` and RENT CAR #41 `4e953c7`

This follows up PRE-ACTIVATION-REVIEW-20261126-01. Runs took place on 2026-11-26. The heads were checked again on 2026-11-30 and had not changed.

**What was done:**
- isolated runs only, with synthetic data, except for reading the old PNEU backups;
- no Apply Changes, no merge, no deploy, no live database change;
- nothing deleted, no secret printed;
- CI was reused, because the code did not change: PNEU 45657101337 (462 passed, 1 skipped) and RENT CAR 45657937072 (333 + 91).

## Verdict
| App | Code | Operations | Verdict |
|---|---|---|---|
| PNEU MOUHIM `5dae30e` | ready (CI, 4 gates, R2 round trip, roles, alerts) | blockers below | **NO-GO (operational)** |
| RENT CAR `4e953c7` | ready (CI, drill 16/16, roles) | blockers below | **NO-GO (operational)** |

Both are blocked only by steps that need the owner's access or approval. No code defect was found.

## PNEU: proven (evidence: `pneu/r2-roles-alerts-5dae30e.json`)
1. **Old data preserved and restorable.**
   - The old environment's R2 bucket is reachable from the candidate: 9 archives, newest **2026-11-25 02:00 UTC**.
   - The archive is AES-256 encrypted; reading it without the password is refused.
   - Restored into a **new** isolated database: 81 tables, schema up to `2026_11_13_235900`. The live data was untouched.
   - The archive's `public/` folder contained only `lost+found`, so there was no uploaded file on the old volume at that date.
2. **Real R2 round trip with the candidate.**
   - An encrypted backup was written to R2, under a separate prefix `drill-20261126/`.
   - Restored **from R2** into a new database: **75/75 tables identical** (548 rows).
   - The private receipt has the same SHA-256; `stock:verify` is OK.
3. **PostgreSQL role separation.**
   - Migrations run only with the owner role.
   - The runtime role (DML only) runs every start-up step and makes backups.
   - CREATE, DROP, ALTER and TRUNCATE are refused, as are deleting the activity log, cross-database access and CREATE DATABASE.
   - The backup role is read-only and can `pg_dump`.
4. **Schedule and alerts.**
   - `backup:run` runs at 02:00 and `backup:monitor` at 08:00.
   - A forced R2 failure gives exit 1, plus an in-app alert to the owners and a failure e-mail ("Échec de la sauvegarde…").
5. **Release gates on the same image (2026-11-25, reused):** clean-install 20/20, drill 15/15, rehearse 20/20, topology 21/21.

## PNEU: blockers (owner)
- **E-mail alerts will not reach anyone today.** The old environment has `MAIL_MAILER` only: no SMTP host and no `BACKUP_NOTIFY_EMAIL`. Configure the `MAIL_*` variables and `BACKUP_NOTIFY_EMAIL` in the new environment, then test once.
- **New bucket `mouhim-client-backups`:** its scoped key is in staged variables that have not been applied. Repeat the R2 round trip with that key once it is applied (the same procedure; only the key changes).
- **Fresh backup right before the switch.** The newest archive is from 2026-11-25. Let the 02:00 run happen, or trigger one, then restore it in isolation as in point 1.
- **Restore target:** the server must have the role `postgres` (the dump owner). Railway has it; a non-Railway server needs it created first.
- **Runtime role on Railway:** today the runtime uses the bootstrap superuser. Create the owner, runtime and backup roles as proven, run `migrate --force` once as the owner, then switch `DB_USERNAME`/`DB_PASSWORD`.
- **Business:** the real first paper invoice number approved on the numbering page, then acceptance in the shop.
- **The Cloudflare API token** this session used expired on 2026-11-25 23:59:59 UTC, so bucket listing through the API is unavailable. The R2 work above used the application's own S3 keys.

## RENT CAR: proven (evidence: `rent-car/results/drill-roles-s3-4e953c7*.json`)
**Drill 16/16** on the final head, run as separated roles (PostgreSQL 16):
- **Migrations:** run by the owner role. **The runtime role cannot migrate** (it cannot create the migrations table), so preDeploy must use an owner URL.
- **Runtime role:** the server, the synthetic books (deposit, rent, refund, reversal, deposit return) and the encrypted backup all run as the runtime role.
- **Off-site:** S3 path (`BACKUP_OFFSITE_REQUIRED=true`, `BACKUP_KEEP_LOCAL=false`), 3 objects verified.
- **The app's own `backup-drill`:** fetched from off-site, checked every SHA-256, restored into a new database (59 tables, 1 file identical), and refused a wrong passphrase.
- **Refused for the runtime role:** CREATE, DROP, ALTER and TRUNCATE; UPDATE on the append-only payments table; access to another database (with CONNECT revoked from PUBLIC).
- **Guard confirmed:** the backup refuses a `BACKUP_DIR` on the same disk as `STORAGE_DIR` unless `BACKUP_KEEP_LOCAL=false`.

## RENT CAR: blockers (owner)
- **The old demo data has NO backup anywhere.**
  - Railway volume backups exist for none of the 5 volumes in the project; there is no R2 archive; the databases have no TCP proxy.
  - Before any switch, 🔒 approve one of these: (a) a manual Railway backup of `postgres-volume` (185 MB) and `rent-car-app-volume` (87 MB); or (b) a temporary TCP proxy plus `pg_dump`, and a copy of the files through the app's `backup`.
  - The same applies to the old OCR TEST project.
- **Real R2 not proven:** the off-site S3 path was proven against a local S3-compatible stand-in (`moto`), not R2. The key for `fleetora-client-backups` is staged and not applied. Repeat the same script with that key.
- **No backup schedule on Railway.** `ops/backup-nightly.sh` is meant for the company host. On Railway, the nightly backup must run inside the service that owns `/data` (a separate cron service has no `/data`). This needs an owner decision; no feature was added during the freeze.
- **Runtime role on Railway:** as for PNEU, set preDeploy `DATABASE_URL` to an owner role (e.g. `MIGRATION_DATABASE_URL`) and the app to the runtime role.
- **Business:** the manager runs the 20 acceptance steps (`docs/ACCEPTANCE_TEST_PLAN_AR.md` §7) on a separate Staging.

## "Two working copies" at handover
For each app: (1) the old environment, untouched and preserved (PNEU: archives verified; RENT CAR: **missing**, see the first blocker), and (2) the new environment from the frozen SHA. The switch happens only after the blockers above are cleared and the owner signs.

```yaml
schema_version: 1
app_id: "pneu-mouhim,rent-car"
task_id: "PRE-ACTIVATION-REVIEW-20261126-01 follow-up"
agent_role: "executor"
state: "blocked"
head_sha: {pneu: "5dae30e194865310985105e11487784adc25d530", rent_car: "4e953c7b6e3380d3f1e92a93287a476fa7194ae1"}
evidence: ["pneu/r2-roles-alerts-5dae30e.json", "rent-car/results/drill-roles-s3-4e953c7.json", "rent-car/results/drill-roles-s3-4e953c7-drill-report.json"]
reused_evidence: ["CI 45657101337", "CI 45657937072", "2026-11-25 PNEU gates on 5dae30e"]
not_verified: ["real e-mail alert delivery", "new client buckets with their own keys", "Rent Car old data backup", "Rent Car real R2", "Railway runtime roles", "business acceptance"]
next_action: "Owner: approve a backup of the old Rent Car volumes and apply the new buckets' keys"
release: "NOT_APPROVED"
```
