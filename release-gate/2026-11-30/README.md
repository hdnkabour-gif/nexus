# Release blockers: 2026-11-30 (follows PRE-ACTIVATION-EVIDENCE-REVIEW-20261130-01)
No deploy, no merge into `main`, no Apply Changes, nothing deleted, no secret printed or committed.

| # | Blocker | Result | Evidence |
|---|---|---|---|
| 1, 2 | RENT CAR migrate/runtime conflict, including **start** | **Fixed in rent-car-app PR #42 `c347af9`** (based on #41 `4e953c7`). `start` = server only. Migrations run in a separate job with `MIGRATION_DATABASE_URL` (owner). Start-up fails closed on a migration credential present, an unreadable, missing, unknown or checksum-changed schema. +9 tests. CI 46412372426 ✅, OCR container smoke test 46412380096 ✅ | `rent-car/results/prod-pg18-c347af9.json` |
| 3 | Daily backup inside the `/data` service | Fixed in PR #42 (`BACKUP_DAILY_AT`, `BACKUP_TIMEZONE`, advisory lock). It **fired by itself** in the production test: `backup_runs` ok, encrypted, off-site ok | same |
| 4 | PostgreSQL 18, production settings, restart | **14/14** with the exact image (`local/rentcar-rc:c347af9`, `pg_dump` 18.7):<br>- refuses before the migration job, and with the migration credential;<br>- the migration job runs as owner;<br>- production start (`npm run start -w server`, `NODE_ENV=production`) as runtime, without migrating;<br>- HTTPS with a `__Host-` cookie, `Secure` + `HttpOnly`;<br>- books written;<br>- the scheduled backup;<br>- restart with unchanged data;<br>- restore drill from the off-site copy | same |
| 5 | PNEU start-up and migrations with separated accounts | **13/13, no code change** (images `ea55329` → `5dae30e`, PostgreSQL 18):<br>- first deploy on an empty database: the runtime role refuses (creates nothing);<br>- upgrade: the candidate refuses until the owner migration job, then serves;<br>- restart OK;<br>- the runtime role has no DDL and no other database | `pneu/results/roles-boot-pg18-5dae30e.json` |
| 6 | Old RENT CAR demo and OCR TEST | **Procedure ready, not executed** (owner): dashboard volume backups + an application-consistent encrypted archive through `railway ssh` (no public proxy) + an isolated restore. 0 backups found on all 4 volumes | `OLD-DATA-ARCHIVE-PROCEDURE.md` |
| 7 | R2 for both new buckets + SMTP | **Scripts ready, waiting for the keys**:<br>- `pneu/r2-roundtrip-smtp.sh` (validated once on the old bucket: 5/5, mail = log);<br>- `rent-car/prod-pg18.sh` with `R2_ENV`. | scripts |
| 8 | Test scripts on a non-isolated database / DROP | New scripts create **their own** throwaway container (unique name + label + random port), re-check the label before teardown, and issue **no DROP**. The older `2026-11-26` script now refuses to run without the cluster's `system_identifier` attestation | scripts |

## Remaining blockers (owner)
- Apply the **client buckets' scoped keys** (staged, not applied), then run the two R2 scripts. Configure real SMTP + `BACKUP_NOTIFY_EMAIL` for PNEU and confirm the e-mail arrives (manual check).
- Steps 1–3 of `OLD-DATA-ARCHIVE-PROCEDURE.md` for the old Rent Car demo and OCR TEST, **before** any switch.
- On Railway, create the owner and runtime roles, plus a migration job service (Rent Car: `migrate:prod`; PNEU: `php artisan migrate --force` with the owner `DB_*`). Give the web services only the runtime role.
- Review and merge #42 into the release candidate (not into `main`). The PNEU candidate is unchanged.
- Business acceptance (the PNEU first invoice number and shop test; the Rent Car manager's 20 steps) on the TEST copy.
- Exactly two copies per app (TEST + clean CLIENT): see the table in `OLD-DATA-ARCHIVE-PROCEDURE.md`.

Verdict: **NO-GO (operational) for both, with no code blocker left.** The Rent Car change is in PR #42.

## Finalization round (RELEASE-REVIEW-20261130-02), rent-car-app #42 at `660386c`
| # | Item | Result |
|---|---|---|
| 1 | Daily backup: missed slot, restart, dedupe, retry, alert | Scheduler rewritten:<br>- checks every 5 minutes, with **catch-up** of a missed slot;<br>- re-checks `backup_runs` inside the lock, so there is **no second run the same day**, even across instances;<br>- at most 3 retries, 30 minutes apart, then **one failure alert**;<br>- `stop()` never re-arms;<br>- at least once per day, never "exactly once".<br>+7 unit/DB tests, including restart across the slot, sequential replicas, lock loss, a job that cannot start, stop during a run, DST gap and fold. A real double-count bug was caught by these tests and fixed. |
| 2 | `schema_migrations` vs the runtime role | The migration job (`RUNTIME_DB_ROLE`) grants data access and **read-only** `schema_migrations`. INSERT, UPDATE and DELETE are refused (tested). The ledgers stay protected by owner-owned triggers. |
| 1–2 proof | Production test on PostgreSQL 18, image `local/rentcar-rc:660386c` | **25/25** (`rent-car/results/prod-pg18-660386c.json`): everything from the 14/14 run, plus:<br>- `schema_migrations` read-only;<br>- **a missed slot caught up at start-up**;<br>- **no second backup after a restart the same day**;<br>- download of the off-site copy, `verify-backup`, then restore into a **separate** PostgreSQL 18 (127.0.0.1 only) with identical counts. |
| 3 | Archive procedure (old demo, OCR TEST) | **Revised** (`OLD-DATA-ARCHIVE-PROCEDURE.md`): `BACKUP_KEEP_LOCAL=false`, a dedicated archive bucket and key, PostgreSQL **18** (both old DBs are `postgres-ssl:18`), writes paused, secrets read without echo, source inventory, restore of the **downloaded** copy. The old tooling (`781ab81`, `3a2b28b`) is **identical** to the candidate's, apart from the scheduler, so the 25/25 rehearsal applies. |
| 4 | OCR TEST = future TEST copy | Kept; realigned after its archive (procedure, step 4). |
| 5 | Railway CLIENT changes | Prepared, not applied (`RAILWAY-CLIENT-CHANGES-AND-RUN-ORDER.md`). The staged Rent-Client-App still has **preDeploy migrate**, the wrong variable `OFFSITE_REQUIRED`, and source `4e953c7`; PNEU-Client-Web has no SMTP variables. Exact changes and new migration job services are listed. |
| 6 | Run order (R2, SMTP, clean start-up) | Same document, section C. |

## Old-data archive (blocker 6): owner runbook prepared, NOT executed
- **Why owner-run:**
  - `railway ssh` needs an SSH key on the owner's own Railway account;
  - there is no secure way to type secrets into the agent's shell.

  The owner chose "I run it, you guide" (NEXUS #25).
- **[`archive/RUNBOOK.md`](archive/RUNBOOK.md)** gives exact commands for 🟦 PowerShell, 🟩 the SSH shell inside the old service and 🟧 WSL, plus the IDs of every target, the stop conditions, and who does what.
- **[`archive/old-env-archive.sh`](archive/old-env-archive.sh)** runs inside the old service:
  - refuses any service but the exact old target;
  - takes a read-only inventory;
  - runs the app's own `backup.js` (staging in `/tmp`, because OCR TEST has `STORAGE_DIR=/data`);
  - makes a raw AES-256-GCM copy of the whole volume;
  - probes the write key's scope;
  - compares before and after, so a window with writes is refused.
- **[`archive/verify-archive.sh`](archive/verify-archive.sh)** runs in WSL:
  - downloads every object and checks its SHA-256;
  - runs `verify-backup`, then `restore-backup` into a throwaway postgres:18 with no published port;
  - decrypts the volume copy and compares its tree;
  - requires a wrong passphrase to be refused and the read key to be unable to write;
  - compares with the source inventory.
- **Rehearsal 17/17** (`archive/results/`): synthetic data, with tools built at `781ab81` by the script's own build steps. That build caught a real bug: a failed `apt` inside a `&&` chain had passed silently; it is fixed.
- **Not proven yet:** the run on Railway and real R2 (including the real key scopes). That is the owner's step.

## Targeted fix (RELEASE-REVIEW-20261130-03), rent-car-app #42 at `7e95806`
- **Defect fixed:** a local-OK backup whose **R2 copy failed** (`ok=true`, `offsite_ok=false`, exit 3) counted as the day's success and stopped retries. With a required off-site copy, success = `ok AND encrypted AND offsite_ok IS TRUE`; local-only mode is unchanged apart from the encryption requirement.
- **Inside the lock:** the full decision (success, attempt count, retry delay) is re-evaluated.
- **Persistent attempts:** an attempt that leaves no row is recorded as a failed `backup_runs` row, so the counter and the delay survive restarts.
- **DST:** the day runs from one local slot to the next (23 h or 25 h).
- **`BACKUP_RETRY_MINUTES`** is wired up (it was already documented).
- **Grants** are applied in one transaction and refuse the migration role itself, table owners and elevated roles.
- **Tests:** +7, 23 in `release-boot`; CI 46451670156 ✅ (**356 server + 91 web**); OCR smoke test 46451684311 ✅.
- **Production test on PostgreSQL 18, image `7e95806`: 29/29** (`rent-car/results/prod-pg18-7e95806.json`):
  - **R2 down:** the catch-up records `ok=true, offsite_ok=false` and is logged as an off-site failure;
  - **R2 back:** after the retry delay and a restart, it is retried and succeeds (1 failed + 1 full success; the attempt is counted across the restart);
  - then no extra run after another restart;
  - restore of the downloaded copy into a separate PostgreSQL 18, with identical counts.
- **Not claimed:** exactly once; one global alert; a backup on a day when every attempt fails. The S3 stand-in is `moto`; real R2 is still pending the client key.
