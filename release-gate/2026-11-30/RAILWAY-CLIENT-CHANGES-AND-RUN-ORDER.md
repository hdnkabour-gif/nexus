# Railway CLIENT changes (prepared, NOT applied) and the run order for the final tests

The staged patches (PNEU 82, Rent 49) remain **unapplied**. Nothing below has been changed in Railway. Each
🔒 step is applied by the owner. Variable names only; values never appear here.

## A. RENT CAR CLIENT (project lucid-playfulness, staged services)
What the staged configuration says today (read-only, 2026-11-30):
- `Rent-Client-App`:
  - source `release/rent-car-rc-20261125` (= `4e953c7`, **before #42**);
  - start `npm run start -w server`;
  - **preDeploy `node server/dist/src/scripts/migrate.js`**;
  - healthcheck `/api/health/db`, volume `/data`;
  - variables include `DATABASE_URL`, `BACKUP_*`, `OFFSITE_*`, and **`OFFSITE_REQUIRED` (wrong name)**.
- `Rent-Client-DB`: `postgres:18`, volume `/var/lib/postgresql`.

Changes to make 🔒:
1. **Source:** after #42 is reviewed, point to the candidate that includes it, then to `660386c` or its successor once it is merged into the release candidate (not `main`).
2. **`Rent-Client-App` (web, runtime):**
   - **Remove the preDeploy command** (leave it empty);
   - keep start `npm run start -w server`;
   - `DATABASE_URL` = **runtime role** (not `POSTGRES_USER`);
   - **remove `OFFSITE_REQUIRED`** and keep `BACKUP_OFFSITE_REQUIRED=true`;
   - add `BACKUP_DAILY_AT=02:00` and `BACKUP_TIMEZONE=Africa/Casablanca`;
   - keep `BACKUP_KEEP_LOCAL=false`;
   - **must not have** `MIGRATION_DATABASE_URL` or `RUNTIME_DB_ROLE` (start-up refuses the first).
3. **New service `Rent-Client-Migrate`:**
   - same repository and source; start command `npm run migrate:prod -w server`; restart policy **Never**; no volume, no domain;
   - variables `NODE_ENV=production`, `MIGRATION_DATABASE_URL` (owner role), `RUNTIME_DB_ROLE` (runtime role name);
   - run it once before the web service's first deploy, and before every deploy that brings migrations.
4. **Database roles** (once, as `POSTGRES_USER`, through `railway ssh` into `Rent-Client-DB`; not exposed):
   - create `rc_owner` (owns the database and the `public` schema) and `rc_app` (LOGIN, no superuser, no CREATEDB, no CREATEROLE, no BYPASSRLS);
   - `REVOKE CREATE ON SCHEMA public FROM PUBLIC`;
   - `REVOKE CONNECT ON DATABASE postgres FROM PUBLIC`; grant CONNECT on the app database to `rc_owner` and `rc_app`.

   The migration job grants the rest (`RUNTIME_DB_ROLE`: data access, read-only `schema_migrations`). Proven on PostgreSQL 18: `rent-car/prod-pg18.sh`.

## B. PNEU CLIENT (staged services)
What the staged configuration says today:
- `PNEU-Client-Web`: source `release/pneu-rc-20261125` (= `5dae30e`), start `entrypoint.sh web`, healthcheck `/up`, **volume `/app/storage/app`** ✅, no preDeploy. **No `MAIL_*` or `BACKUP_NOTIFY_EMAIL`.**
- `PNEU-Client-Worker`: `entrypoint.sh worker`, no volume ✅.
- `PNEU-Client-DB`: `postgres:18`.

Changes to make 🔒:
1. **`PNEU-Client-Web` and `PNEU-Client-Worker`:** `DB_USERNAME`/`DB_PASSWORD` = **runtime role** (`pneu_app`). Add to web: `MAIL_MAILER=smtp`, `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD`, `MAIL_SCHEME`, `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME`, `BACKUP_NOTIFY_EMAIL`.
2. **New service `PNEU-Client-Migrate`:** same source; start command `php artisan migrate --force`, run through the entrypoint's pass-through (`entrypoint.sh php artisan migrate --force`); restart **Never**; `DB_*` = **owner role** (`pneu_owner`); the same `APP_KEY` and `APP_ENV`.

   Without it, the web service refuses to start: proven for the first deploy and for an upgrade (`pneu/roles-boot-pg18.sh`, 13/13).
3. **Database roles:** `pneu_owner` (owner) and `pneu_app` (runtime), with default privileges granted by `pneu_owner` as in `pneu/roles-boot-pg18.sh`.

## C. Run order (each step only after the previous one passes) 🔒 = owner
1. 🔒 Archive the old Rent Car demo and OCR TEST data: **`archive/RUNBOOK.md`** (owner-run; scripts pinned at `fe2e13f`), which supersedes `OLD-DATA-ARCHIVE-PROCEDURE.md` steps 1–3. **Nothing changes in the old environments before this passes.**
2. Review #42; then 🔒 merge it into the Rent Car release candidate (not `main`), and run CI on the merged SHA.
3. 🔒 Activate the client buckets' scoped keys: `mouhim-client-backups` and `fleetora-client-backups`.
4. **R2 tests with those keys:**
   - PNEU: `pneu/r2-roundtrip-smtp.sh`, with `ENV_FILE` holding the R2 key and the real SMTP settings;
   - Rent Car: `rent-car/prod-pg18.sh`, with `R2_ENV` (section 8 also downloads and restores the R2 copy);
   - a person confirms the PNEU failure e-mail arrived.
5. 🔒 Apply the CLIENT changes in sections A and B, but **do not apply the staged patch as is**: edit it first to remove the web preDeploy and the `OFFSITE_REQUIRED` variable.
6. **Clean start-up of each CLIENT:**
   1. DB up;
   2. role script;
   3. migration job;
   4. web;
   5. first owner/manager created from the bootstrap variables, which are then removed;
   6. `/up` or `/api/health/db` 200;
   7. `/api/health/schema` `upToDate` (Rent Car);
   8. the first scheduled backup recorded (Rent Car: `backup_runs`; PNEU: the 02:00 R2 archive);
   9. restart, with nothing re-run.
7. TEST copies:
   - Rent Car: realign **Fleetora OCR Staging** after its archive;
   - PNEU: realign **PNEU MOUHIM - STAGING** on `5dae30e`.

   Then business acceptance (Rent Car manager's 20 steps; PNEU real first invoice number + shop test).
8. 🔒 Final GO and cutover. Retire the old environments only after their archives are verified and the owner signs.
