# Ordered CLIENT activation: database bootstrap, migration, start-up (PNEU and Rent Car)

**PROCEDURE ONLY. Nothing below has been executed.** Every step needs the owner's explicit authorization, and the two apps are activated separately.

**Never "Apply" a whole staged patch.** A single Apply starts services before roles and migrations exist. Activate one service at a time, in the order below.

**Rules for every step:**
- Secrets are typed only in the owner's terminal or in the Railway UI (never in Git, chat or command arguments).
- PostgreSQL is never exposed publicly.
- No legacy data is migrated, and nothing old is deleted.

## A. Before either activation
1. **Candidates:**
   - PNEU: `release/pneu-rc-20261125` @ **`641dcf177b558b6af6417469a992cbb9daa64323`** (updated 2026-12-02).
     - It is `2437cc2` plus #40 `CompatibleS3Adapter`: no migration and no UI change.
     - CI `46764186046` ✅.
     - Browser check 23/23, reused from `2437cc2`.
     - Status and remaining owner actions: `../2026-12-02/PNEU-COMMERCIAL-ACTIVATION.md`.
   - Rent Car: `release/rent-car-rc-20261125` @ `267c44a`.
2. **Live provider proof (owner-authorized, on the owner's machine, before any client data):**
   - PNEU: `2026-12-01/pneu/r2-roundtrip-brevo.sh` (hardened: exact 12-variable `ENV_FILE`, database identity, proxy isolation) in live mode, on a Linux host with native Docker, using an image built from `2437cc2`. Then **confirmation of receipt** of the e-mail carrying the token.
   - Rent Car: `2026-11-30/rent-car/prod-pg18.sh` section 8 with `R2_ENV` (bucket `fleetora-client-backups`).
3. **Cost headroom:** check it on Railway Hobby before starting new services. Do not keep duplicate staging and client services longer than needed. Never suspend backups to save cost.

## B. PNEU CLIENT (environment `mouhim `, staged patch `1749271b`)
1. **Sources.**
   - `PNEU-Client-Web` (`05b0690b`) and `PNEU-Client-Worker` (`e9b0e600`): `release/pneu-rc-20261125` at the approved commit.
   - **Connect `PNEU-Client-Migrate` (`cd88a2d1`)** to the same commit; it has no source today. Restart policy NEVER, no volume, no domain.
2. **Database only:** start `PNEU-Client-DB` (`130cabbe`, `postgres:18`, volume). No other service yet.
3. **Roles, once, as the bootstrap superuser.**
   - **Superseded 2026-12-02.** The `PNEU-Client-Migrate` job now creates the roles and runs the migrations. It uses passwords that Railway generates, so nobody types one.
   - See `../2026-12-02/pneu/ACTIVATION-RUNBOOK.md` (rehearsal 34/34).
   - The manual path below stays only as a fallback.
   - Use a shell inside the DB service (`railway ssh`), never a public proxy.
   - **Run** the SQL proven in `2026-11-30/pneu/roles-boot-pg18.sh` lines 21–29, with the client database name instead of `pneu`:
     - `pneu_owner` owns the database and the `public` schema;
     - `pneu_app` is LOGIN with DML only;
     - `REVOKE CREATE ON SCHEMA public FROM PUBLIC`, `REVOKE CONNECT … FROM PUBLIC`;
     - default privileges are granted **by `pneu_owner`**.
   - **Set the passwords with `\password pneu_owner` and `\password pneu_app`** (hidden prompt), not inline.
   - **Verify:** `\du` shows no superuser, CREATEDB, CREATEROLE or BYPASSRLS on either role.
4. **Migration job:** `PNEU-Client-Migrate` with `DB_USERNAME`/`DB_PASSWORD` = **`pneu_owner`**, and the same `APP_KEY` / `APP_ENV=production` as Web.
   - Run once: `entrypoint.sh php artisan migrate --force` must exit 0.
   - A second run must report nothing to migrate.
5. **Web** (`DB_USERNAME`/`DB_PASSWORD` = **`pneu_app`**):
   - `RUN_SCHEDULER` must not be `false`: the 02:00 backup runs here, next to the volume and the R2 variables.
   - The five Brevo variables are already set.
   - Remove the old SMTP variables (`MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD`, `MAIL_SCHEME`).
   - `OWNER_*` are set for the first start only.
   - **On start, the entrypoint:**
     - caches the config;
     - runs `migrate --force` (a no-op as `pneu_app`; it **refuses to start** if a migration is pending);
     - runs `db:seed` (reference data);
     - creates the first owner from the environment;
     - creates the storage link;
     - runs `secure-receipts --boot`, starts the scheduler and opens the server.
6. **Worker:** `DB_*` = `pneu_app`, `entrypoint.sh worker` (queue only).
7. **Checks:**
   - `/up` returns 200;
   - the Railway deployment commit is the approved commit;
   - in a Web shell, `php artisan app:go-live-audit` shows `Backup alert e-mail: PASS (configuration only…)`;
   - `--strict` passes only after step 8.
   - **The one real test e-mail (added 2026-12-02):**
     - run it now, before the first backup exists: `php artisan backup:monitor` in a Web shell;
     - it sends exactly one "unhealthy backup" alert through Brevo;
     - verify the message id in the Brevo log, and receipt in the mailbox;
     - details: `../2026-12-02/PNEU-COMMERCIAL-ACTIVATION.md` §8.
8. **Owner bootstrap:**
   - first login; **2FA is forced** (D-47);
   - **approve the exact first invoice number** (paper series + 1);
   - then remove `OWNER_*` from the variables.
9. **First scheduled backup:**
   - after 02:00, an encrypted archive is in `mouhim-client-backups`;
   - restore it in isolation (as in step A.2) before any real data;
   - the in-app alert and e-mail paths are already proven.
10. **Restart Web once:** nothing is re-created (the migration is a no-op, the seed is idempotent, the owner already exists).
11. **Business acceptance in the shop:** sale, workshop and admin screens on phone and tablet, in French and Arabic; permissions. Then the owner's GO.

## C. Rent Car CLIENT (environment `production`, staged patch `fdbf3015`)
1. **Sources.**
   - `Rent-Client-App` (`10a7715b`): today `fix/release-migration-boot-backup-schedule`. **Point it to `release/rent-car-rc-20261125` @ `267c44a`** (same tree, correct provenance).
   - **Connect `Rent-Client-Migrate` (`6b21e293`)** to the same commit. Restart NEVER, no volume, no domain.
2. **Database only:** start `Rent-Client-DB` (`adb870fe`, `postgres:18`, volume).
3. **Roles, once** (`railway ssh` into the DB service):
   - SQL proven in `2026-11-30/rent-car/prod-pg18.sh` lines 30–37, with the client database name: `rc_owner` (owner) and `rc_app` (LOGIN, no elevated attributes), `REVOKE CREATE` / `CONNECT` from `PUBLIC`, default privileges by `rc_owner`;
   - passwords with `\password`.
4. **Migration job:** `MIGRATION_DATABASE_URL` = `rc_owner`, `RUNTIME_DB_ROLE=rc_app`, `NODE_ENV=production`.
   - Run once, which also grants the runtime role data access and **read-only** `schema_migrations`.
   - Must exit 0.
5. **App** (`DATABASE_URL` = **`rc_app`**):
   - **no `MIGRATION_DATABASE_URL`**: start-up refuses it;
   - `BACKUP_DAILY_AT` (HH:MM) and `BACKUP_TIMEZONE`: without `BACKUP_DAILY_AT` no scheduled backup runs, and this is not a boot check;
   - `BACKUP_OFFSITE_REQUIRED=true`, `BACKUP_KEEP_LOCAL=false`, `OFFSITE_S3_*` with the scoped key of `fleetora-client-backups`;
   - manager bootstrap variables for the first start only.
6. **Checks:**
   - `/api/health/db` 200;
   - `/api/health/schema` `upToDate`;
   - the deployment commit is `267c44a`;
   - the first scheduled backup is recorded in `backup_runs` with `ok`, `encrypted` and `offsite_ok` all true;
   - restore it from R2 in isolation (step A.2).
7. **Restart once:** no second backup on the same day; nothing re-run. Remove the bootstrap variables.
8. **Business acceptance:** the manager's 20 steps (`docs/ACCEPTANCE_TEST_PLAN_AR.md` §7). Then the owner's GO.

## D. Rollback before real data
- **Stop the new services (owner).** The databases and volumes are kept.
- **No schema rollback is needed:**
  - PNEU: no migration changed since `5dae30e`;
  - Rent Car: the release migrations were proven on PostgreSQL 18.
- **Code rollback** means pointing the source back to the previous approved commit.
- **Old environments** stay untouched until the owner authorizes their retirement separately.
