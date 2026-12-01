# Final integrated release validation: 2026-12-01

**Scope:** build and runtime checks of the integrated candidates, after the four merges authorized by the owner (into the release candidates, not `main`).

**Boundaries:**
- no merge, deploy, Railway Apply or `main` change;
- no live R2 write, no real e-mail, no real customer data;
- Railway was read only where stated, variable **names** only.

## 1. Integrated candidates (exact)
| App | RC | Integrated SHA | Tree = reviewed head | Post-merge CI |
|---|---|---|---|---|
| PNEU | #34 | `5c28c45fe7b5c3136074d4b7a353be44d56af610` | = `740a03a` (#38, on #36) | [46658657963](https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM/actions/runs/46658657963) ✅ Pint 545 files; Pest 521 passed, 1 skipped (4996 assertions) |
| Rent Car | #41 | `267c44a801f50b5999d8872a1f0a4fe6efe5f63c` | = `7e95806` (#42) | CI [46658726631](https://github.com/hdnkabour-gif/rent-car-app/actions/runs/46658726631) ✅ 356 server + 91 web; OCR smoke [46658726580](https://github.com/hdnkabour-gif/rent-car-app/actions/runs/46658726580) ✅ |
| NEXUS | #25 | `329163f77883d832a7681314f5e2ee2edc12f604` | n/a | console, contracts and monitor-core workflows ✅ |

## 2. PNEU: exact image built from the final lock (`local/pneu-rc:5c28c45`)
**Build:**
- a **full** build of the unmodified Dockerfile, from `git archive 5c28c45`;
- sandbox-only plumbing: the proxy CA and HTTPS Debian mirrors during the build, removed or restored in the last layer.

**Verified in the image:**
- the revision label and `/app/REVISION` are both `5c28c45`;
- no CA, mirror or Dockerfile left behind;
- **139 installed production packages = 139 locked, 0 mismatches, no dev package**: Filament 5.12.1, Livewire 4.4.9, Symfony 8.1.12, Brevo bridge 8.1.10, league/csv 9.29.1;
- **`composer audit` inside the image: 0 advisories, 0 abandoned**. This is an independent reproduction of #37: 29 → 0.

| Gate (on the exact image) | Result | Evidence |
|---|---|---|
| Clean install + strict go-live audit with **cached** config:<br>- the owner's mail shape (same address, set explicitly);<br>- re-cached without `BACKUP_NOTIFY_EMAIL` → refused and named;<br>- re-cached with it → PASS | **25/25** | `pneu/results/clean-install-5c28c45.json` |
| Backup → restore drill:<br>- real `backup:run`, encrypted;<br>- restore into a new database and folders;<br>- tables and figures compared | **15/15**:<br>- 3/3 files encrypted;<br>- 74 tables identical | `pneu/results/drill-5c28c45.json` |
| **Browser** (Playwright Chromium, real image, internal network):<br>- owner 2FA redirect (D-47);<br>- products table and its search;<br>- customer form;<br>- top-bar search;<br>- **full sale in the browser** (customer, tyre + service, technician, cash, confirm);<br>- workshop board (start, note);<br>- DB checks (sale paid, stock 5→4, work order in progress with note and technician) | **22/23** recorded assertions. **FAIL: top-bar search** (HTTP 500, SQLSTATE HY093) | `pneu/results/ui-check-5c28c45.json` |

**Top-bar search defect:**
- **Pre-existing:** the same failure occurs on the earlier candidate `5dae30e` (Filament 5.11.1), so it is not caused by #38. It was introduced in `ea55329`.
- **Effect:** every non-empty top-bar search that reaches customers fails. That is the "barre de recherche unique" of §5.
- **Cause:** `CustomerResource::modifyGlobalSearchQuery()` cleared Filament's conditions but not their bindings.
- **Fix:** separate narrow draft **[Pneumatiques-MOUHIM#39](https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM/pull/39)** (`6062d1e`, 1 file +6/−2). It overrides `applyGlobalSearchAttributeConstraints()` with the sale-screen rules.
- **Fix evidence:**
  - regression test: 7 cases, all failing before;
  - CI [46666567491](https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM/actions/runs/46666567491) ✅ Pint 546 files; 528 passed, 1 skipped;
  - the same browser check on image `6062d1e` (code-only overlay on `5c28c45`): **23/23**, no HY093 (`pneu/results/ui-check-6062d1e.json`).

**Not covered by the browser check:**
- desktop viewport only (no phone or tablet);
- French only (Arabic and RTL not exercised);
- HTTP locally (Railway serves HTTPS, and the app forces https links there).

**Reused, unaffected (not re-run):**
- `rehearse.sh` and `topology.sh` (upgrade and volume-layout replays of the old deployed version): the CLIENT is a clean install;
- `roles-boot-pg18.sh` 13/13 on `5dae30e`: **0 migration or seeder changes** between `5dae30e` and `5c28c45`.

## 3. Brevo HTTPS successor of `r2-roundtrip-smtp.sh`
**Script:** `pneu/r2-roundtrip-brevo.sh`, with `pneu/drill-php/*` and `pneu/mock-brevo.cjs`. It follows the revised CLIENT document, section 4. The old script stays **historical: do not run**.

**Mock mode on the exact image `5c28c45`: 33/33 PASS** with the first version of the script (`pneu/results/r2-brevo-mock-5c28c45.json`; overall status `MOCK_PASS_NOT_A_PROVIDER_PROOF`). **Superseded by section 7:** the hardened script ran 38/38 on the final RC.
- **R2 round trip:**
  - pinned revision checked;
  - configuration validated without printing values;
  - non-empty source (tables, public and private files);
  - encrypted archive under `drill-<run>/` only (every file entry encrypted), with a pre-existing object outside the prefix proved untouched;
  - restore into a **distinct** database: every table identical, every public and private file identical by SHA-256.
- **Mail:**
  - static mail configuration PASS;
  - **invalid key, quota and timeout** (local HTTPS mock, `api.brevo.com` pinned, test CA generated per run): backup fails (exit 1), the sanitized category is named, exactly one mail request, no mail accepted, **in-app alert every time**;
  - positive alert: provider message id recorded, run token in the subject, in-app alert.
- **Hygiene:** 0 secret value in any captured output; nothing left behind.

**Live-mode guards, proven to refuse before any contact** (4/4 with the first version; **25/25 after hardening, see section 7**; exit 2, no value echoed, no container started):
- missing owner authorization phrase;
- `ENV_FILE` not 0600;
- SMTP variables, quoted values or a non-R2 endpoint;
- wrong image commit.

**Live mode (owner only):**
- one synthetic archive and **one** real e-mail, with the token in the subject;
- the negative paths stay on the mock, and forced failures never call R2;
- the status stays `BLOCKED_PENDING_RECEIPT` until a person confirms receipt.

## 4. Rent Car: integration conditions not already covered
**Evidence reused unchanged** (`267c44a` = `7e95806` tree):
- `rent-car/prod-pg18.sh` **29/29** (roles, migration job, scheduler, R2 outage/retry, downloaded-copy restore);
- post-merge CI.

Staged CLIENT patch (`fdbf3015`), **variable names** checked against the code's own boot rules:

| Service | Present | Absent (as required) | Note |
|---|---|---|---|
| Rent-Client-App | `DATABASE_URL`, **`BACKUP_DAILY_AT`** (without it the in-service scheduler never starts; this is not a boot check), `BACKUP_TIMEZONE`, `BACKUP_OFFSITE_REQUIRED`, `BACKUP_RETRY_MINUTES`, `BACKUP_KEEP_LOCAL`, `BACKUP_PASSPHRASE`, `BACKUP_DIR`, `STORAGE_DIR`, `OFFSITE_KIND`, `OFFSITE_S3_*` | `MIGRATION_DATABASE_URL` (boot refuses it), `OFFSITE_REQUIRED` | preDeploy empty. **Source is still `fix/release-migration-boot-backup-schedule`** (same tree): point it to `release/rent-car-rc-20261125` @ `267c44a` |
| Rent-Client-Migrate | `MIGRATION_DATABASE_URL`, `RUNTIME_DB_ROLE`, `NODE_ENV` | — | **no source yet** |

## 5. PNEU: where the scheduled backups run (question in section 2 of the revised document)
- **Scheduler location:** the entrypoint runs `schedule:work` **inside the web container** unless `RUN_SCHEDULER=false`.
- **Staged services (`1749271b`):**
  - Web runs `entrypoint.sh web`, with `RUN_SCHEDULER` not false, the volume, the backup bucket variables and `BACKUP_NOTIFY_EMAIL`. **Backups run where the files and R2 settings are.**
  - The Worker runs `queue:work` only. The application queues nothing (no `ShouldQueue`, no dispatch), so the Worker's missing volume holds no files.
  - Migrate `cd88a2d1` has **no source yet**.
- **Web start-up:** the web entrypoint also runs `migrate --force` and `db:seed --force` at every start. With the runtime role this is a no-op when the schema is current, and **refuses to start** (fail closed) when a migration is pending. Proven 13/13.

## 6. Remaining operational blockers (updated after section 7)
1. ~~**PNEU top-bar search**~~ **resolved.** #39 was reviewed (PASS) and merged into the RC by ChatGPT with owner authorization. The final RC is `2437cc2`, with CI ✅ and the browser check at 23/23 (section 7).
2. **Live provider proof**, owner-authorized and on the owner's machine. Mail and R2 status stay **BLOCKED** until then.
   - **PNEU:** `r2-roundtrip-brevo.sh` in live mode with the hardened script (section 7), then the **owner's confirmation of receipt**. Run it on a Linux host with native Docker. The script relies on `--network host`, which is validated there; under Docker Desktop, host networking must be enabled.
   - **Rent Car:** `rent-car/prod-pg18.sh` section 8 with `R2_ENV` (`fleetora-client-backups`).
3. **Railway CLIENT activation** following [`ACTIVATION-PROCEDURE.md`](ACTIVATION-PROCEDURE.md):
   - connect the two migration services to the exact commits and the Rent app to the RC branch;
   - create the roles, with **actual grants and credential values to be verified**;
   - activate in order, **not** by applying whole patches;
   - check cost headroom.
4. **Business acceptance:**
   - PNEU: owner 2FA, exact first invoice number, sale, workshop and admin screens on phone and tablet, Arabic;
   - Rent Car: the manager's 20 steps.
5. **Owner release authorization** for each application, separately.

## 7. Live-rehearsal safety fixes (review [nexus#25 comment 7314608906](https://github.com/hdnkabour-gif/nexus/pull/25#issuecomment-7314608906)) and the final RC
**Final PNEU RC #34:**
- `2437cc24cbe241398f299abaa1813c7bc2048009`, the merge of #39 by ChatGPT with owner authorization;
- tree identical to the reviewed `6062d1e` (0-line diff);
- post-merge CI [46670524907](https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM/actions/runs/46670524907) ✅: Pint 546 files; Pest 528 passed, 1 skipped (5003 assertions).

**Affected checks only, on image `local/pneu-rc:2437cc2`** (a code-only overlay on the full-build `5c28c45` image; no dependency, Dockerfile or `docker/` change):
- the revision label and `/app/REVISION` are both `2437cc2`;
- browser check **23/23** (`pneu/results/ui-check-2437cc2.json`): top-bar search finds the customer, no HY093;
- the baseline counts are corrected: **22/23** on `5c28c45`, **23/23** on `6062d1e` (recorded assertions).

| Finding | Fix in `r2-roundtrip-brevo.sh` / `drill-php` | Proof (synthetic values) |
|---|---|---|
| Arbitrary extra `ENV_FILE` entries were passed to Docker | **Exact allowlist of 12 names.** Unknown, duplicate or malformed lines are refused, as are bare `NAME` lines (inherited), `export`, a leading space, lower-case names, quotes, surrounding spaces and control characters. **Docker receives only a sanitized copy of the 12 values**, written by the script (0600); the owner's file is never passed | Harness **25/25** (`pneu/results/r2-brevo-guards-2437cc2.json`): 16 one-defect cases (`DB_URL`, `DB_HOST`, a proxy, SMTP, `BACKUP_S3_ROOT`, an unknown variable, a duplicate, bare, export, leading space, lower-case, quotes, trailing space, a missing variable, a non-R2 endpoint, another bucket) plus authorization, 0644 and wrong image. Each refuses with exit 2 before any container, without echoing a value. Mock run: "docker receives only the 12 allowed variables" ✅ |
| `DB_URL` could redirect the database connection | `DB_URL` is **forced empty** in every run and **refused if set** (`_boot.php`, before any connection), together with any host, port, database or default connection other than the drill's | Harness: injected `DB_URL`, redirected host and port mismatch all refused before any connection (`--network none`); positive control accepted |
| Resolved connection not proven before writes | **Every container run** first runs `db-identity.php`, which checks the cluster `system_identifier` read from this run's PostgreSQL container, then (`&&`) migrate, seed, approval or write | Harness: a second PostgreSQL behind the same name and port is **refused (exit 3), 0 tables written**. Mock run: identity ✅ before the setup |
| Mock paths inherited proxies; the forced-failure endpoint could be routed | Setup, mock and forced-failure runs receive **no proxy variable** (`no_proxy=*`). Only live `--egress` runs (bucket snapshot, backup, archive check, restore, live alert) get the caller's proxies **by name**, with `NO_PROXY=127.0.0.1,localhost,::1,pneu-rc-db` forced, so the forced-failure endpoint `127.0.0.1:9` never goes through a proxy | Full mock run **with the caller's environment polluted** (proxies to a closed port, a synthetic `DB_URL`): **38/38** (`pneu/results/r2-brevo-mock-2437cc2.json`); probe "no proxy variable visible, `no_proxy=*`" ✅ |
| Mock binding / readiness not fail-closed | A bounded probe **in a host-network container** (the namespace of the mock and the app runs) reads `/proc/net/tcp*` and requires **exactly `127.0.0.1:443`**, plus a TLS request with the run's CA within 3 s. If not ready, nothing runs. The `ss` check this replaces was **silently skipped** where `ss` was absent; the unbounded `curl` probe **hung** on a listener that never answers. Both are fixed | Harness: 443 held by a listener that never answers → refused, bounded, before any database or test |

**Status unchanged:** real e-mail and R2 stay **BLOCKED** until the owner-authorized live run and the confirmation of receipt. No live test, merge, deploy or Railway Apply was performed.
