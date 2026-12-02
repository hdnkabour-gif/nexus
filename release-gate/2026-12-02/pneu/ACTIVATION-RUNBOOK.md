# PNEU CLIENT activation runbook: B.1–B.10 with the no-typed-password role job (2026-12-02)

This replaces the manual `\password` step (B.3) of `../../2026-12-01/ACTIVATION-PROCEDURE.md`. Roles are now created the way the deployed Fleetora client was:
- a one-shot migration job, run from the exact release image, creates the roles;
- it uses passwords that Railway generates and holds.

**Nobody types, sees or copies a database password.**

**Status: PREPARED, NOT APPLIED.**
- Nothing was staged or deployed on Railway.
- The owner is editing the same staged patch (the Brevo and R2 keys). Two concurrent writers could lose values.

## 1. The bootstrap job (tested)
| Item | Value |
|---|---|
| File | `railway-client-bootstrap.php` (sha256 `0c11b3fc9b9d23f95ae0fc21d07f197f8e4837c2098ba2478a2f29fb17372ab7`) |
| Railway start command | Printed by `./railway-start-command.sh`. The file is embedded as base64 (about 19 KB, like the Fleetora job). No secret is involved |
| Rehearsal | `test-railway-client-bootstrap.sh` → `results/railway-client-bootstrap-641dcf1.json`: **40/40** on throwaway PostgreSQL 18, image `641dcf1`. The exact start command goes through the image's own entrypoint |

**What it does:**
1. It refuses unless:
   - it runs in production;
   - the database host is **exactly `pneu-client-db.railway.internal`**. Railway names private hosts after the service, as observed for `rent-client-db`; the legacy `postgres-ekyj` or any other service is refused;
   - the job connects as `pneu_owner` with the owner password;
   - the bootstrap account is a separate superuser;
   - the two role passwords are distinct and at least 16 characters long;
   - no password is a placeholder (words such as changeme, placeholder, password, secret, example), an unrendered Railway reference (`${{…}}`), or a low-variety value (fewer than 8 distinct characters).
2. In one serialized transaction, with server statement logging off for the session, it creates `pneu_owner` and `pneu_app`:
   - LOGIN, with no elevated attributes;
   - **only on an empty database**.
3. It sets ownership and privileges:
   - `pneu_owner` owns the database and the schema;
   - PUBLIC loses CREATE, and loses CONNECT on the client and `postgres` databases;
   - default privileges are granted by `pneu_owner`.
4. It runs `migrate --force` as `pneu_owner`. The bootstrap and runtime secrets are removed from that process, and any cached configuration is bypassed.
5. It makes the `migrations` history read-only for `pneu_app`.
6. It verifies `pneu_app`:
   - no CREATE, and no access to the `postgres` database;
   - data rights on every table and sequence;
   - a runtime `migrate --force` is a no-op.
7. It prints `PNEU_BOOTSTRAP_ROLES_OK` and `PNEU_MIGRATIONS_AND_GRANTS_OK applied=N`. On failure it prints a fixed reason only.

**What the rehearsal proved:**
- **13 refusals before any change:**
  - APP_ENV;
  - a loopback, legacy or other service host;
  - owner user, owner password, bootstrap identity;
  - identical passwords, missing password;
  - placeholder, unrendered reference, low-variety and placeholder bootstrap passwords;
- **first run on an empty database:**
  - 34 migrations, all tables owned by `pneu_owner`;
  - `pneu_app` cannot create tables, cannot write the history and cannot open `postgres`;
  - `pneu_app` can read and write data;
  - PUBLIC cannot connect;
- **Web as `pneu_app`:**
  - up, with `secure-receipts safe=yes`;
  - restart up, and one owner account;
- **re-run (redeploy) is idempotent.** This is also the upgrade job for later releases;
- **refusals:**
  - elevated runtime role;
  - runtime role made a member of the owner role;
  - non-empty database without roles (nothing created);
- **0 password occurrences** in all job logs.

## 2. Exact service configuration
**Values** are literals or Railway references; no secret value appears below.
**Owner-only values** are marked **(owner)**.

### PNEU-Client-DB `130cabbe` (postgres:18, volume)
Keep `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB` and `PGDATA`.

`MIGRATION_ROLE_PASSWORD` and `APP_RUNTIME_ROLE_PASSWORD` must be **generated** values:
- in the Railway Variables UI, "Generate" or `${{secret(32)}}`;
- distinct, at least 16 characters each.

If they are placeholders, the job refuses (fail-closed). `MIGRATION_ROLE_NAME` and `APP_RUNTIME_ROLE_NAME` are not used; the roles are fixed as `pneu_owner` and `pneu_app`.

### PNEU-Client-Migrate `cd88a2d1`
**Service settings:**
- source: `hdnkabour-gif/Pneumatiques-MOUHIM`, branch `release/pneu-rc-20261125`, commit `641dcf177b558b6af6417469a992cbb9daa64323`;
- start command: the output of `./railway-start-command.sh`;
- restart policy NEVER; no volume; no domain.

| Variable | Value |
|---|---|
| `APP_ENV` / `APP_DEBUG` | `production` / `false` |
| `APP_KEY` | `${{PNEU-Client-Web.APP_KEY}}` |
| `LOG_CHANNEL` / `RUN_SCHEDULER` | `stderr` / `false` |
| `CACHE_STORE` / `SESSION_DRIVER` / `QUEUE_CONNECTION` | `database` |
| `DB_CONNECTION` / `DB_PORT` / `DB_SSLMODE` | `pgsql` / `5432` / `prefer` |
| `DB_HOST` | `${{PNEU-Client-DB.RAILWAY_PRIVATE_DOMAIN}}` |
| `DB_DATABASE` | `${{PNEU-Client-DB.POSTGRES_DB}}` |
| `DB_USERNAME` / `DB_PASSWORD` | `pneu_owner` / `${{PNEU-Client-DB.MIGRATION_ROLE_PASSWORD}}` |
| `BOOTSTRAP_DB_USER` / `BOOTSTRAP_DB_PASSWORD` | `${{PNEU-Client-DB.POSTGRES_USER}}` / `${{PNEU-Client-DB.POSTGRES_PASSWORD}}` |
| `MIGRATION_ROLE_PASSWORD` / `APP_RUNTIME_ROLE_PASSWORD` | `${{PNEU-Client-DB.MIGRATION_ROLE_PASSWORD}}` / `${{PNEU-Client-DB.APP_RUNTIME_ROLE_PASSWORD}}` |

### PNEU-Client-Web `05b0690b` (no bootstrap or migration credential)
| Variable | Value |
|---|---|
| `DB_HOST` / `DB_PORT` / `DB_DATABASE` / `DB_SSLMODE` | as for Migrate |
| `DB_USERNAME` / `DB_PASSWORD` | `pneu_app` / `${{PNEU-Client-DB.APP_RUNTIME_ROLE_PASSWORD}}` |
| **Remove** | `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD`, `MAIL_SCHEME` (still staged on 2026-12-02) |
| `MAIL_MAILER` | `brevo` |
| `BREVO_API_KEY` | **(owner)** the new key `PNEU-MOUHIM-RAILWAY-20261202` |
| `BACKUP_S3_KEY` / `BACKUP_S3_SECRET` | **(owner)** the new R2 key for `mouhim-client-backups` only |
| `RUN_SCHEDULER` | **`false` at first start.** Set it to `true` only after the single test e-mail (B.7) is both accepted (Brevo message id) and received. The 02:00 backup then runs here |
| `OWNER_*` | **(owner)** first start only; remove after B.8 |

Must **not** exist on Web: `BOOTSTRAP_DB_*`, `MIGRATION_ROLE_PASSWORD`, `APP_RUNTIME_ROLE_PASSWORD`, `MIGRATION_DATABASE_URL`.

### PNEU-Client-Worker `e9b0e600`
- `DB_*`: as for Web (`pneu_app`).
- `BREVO_API_KEY` = `${{PNEU-Client-Web.BREVO_API_KEY}}`.
- `RUN_SCHEDULER` = `false`.

## 3. Order (agents execute every step that needs no typed secret, after the owner's five key steps)
| Step | Who | Action / proof |
|---|---|---|
| 0 | owner | Brevo key and R2 keys in Railway; GitHub drill secrets deleted (`../PNEU-COMMERCIAL-ACTIVATION.md` §7) |
| B.1 | agent | Stage §2 in **one** merge, then re-read the patch (names only). Expected: Migrate has its source and start command; Web has no SMTP or bootstrap variables |
| B.2–B.4 | agent | Commit the patch. Deploy order: DB, then Migrate. **Proof:** the Migrate log shows `PNEU_BOOTSTRAP_ROLES_OK` and `PNEU_MIGRATIONS_AND_GRANTS_OK applied=34`, with exit 0 |
| B.5–B.6 | agent | Deploy Web, then Worker. If Railway starts them before Migrate finishes, they fail closed and are restarted, as proven: the runtime role cannot create anything. **Proof:** `/up` 200 and commit `641dcf1` on all three app services |
| B.7 | agent | Web shell: `php artisan app:go-live-audit` shows PASS (configuration). Then **the single real e-mail**: `php artisan backup:monitor`. With the scheduler off, no backup exists yet. **Proof:** Brevo message id `requests` → `delivered`, and receipt in the mailbox |
| B.7b | agent | Only after both proofs: set Web `RUN_SCHEDULER=true` and restart Web once. The scheduler and the 02:00 backup are now active |
| B.8 | owner | First login with forced 2FA; approve the exact first invoice number (paper series + 1); then remove `OWNER_*` |
| B.9 | agent + owner | After 02:00: encrypted archive in `mouhim-client-backups`. Then an isolated restore (one-shot job, same pattern as Fleetora's `railway-acceptance-restore.mjs`; prepared when the first archive exists) |
| B.10 | agent | Restart Web once: nothing is re-created |
| B.11 | owner | Business acceptance in the shop (phone and tablet, FR and AR), then GO |

**Tooling caveat:**
- the shell steps in B.7 need `railway ssh`;
- if the agent's proxy cannot open it, the owner runs those two commands;
- the agents still verify the Brevo log and the mailbox.

**Rollback before real data:** stop the new services; the database volume is kept; the old version (`main` @ `ea55329`) stays untouched.
