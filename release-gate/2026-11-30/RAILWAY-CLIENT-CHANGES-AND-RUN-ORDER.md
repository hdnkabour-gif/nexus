# Railway CLIENT changes and ordered commercial activation — revised 2026-11-30

**PREPARATION ONLY — NO-GO for real client data. No merge, Apply, deployment, migration, mail send, service retirement or purchase authorized by this document.** Supersedes the earlier SMTP and legacy archival instructions in this file; history is retained in Git. NEXUS #24/#25 and PNEU #35 record owner decisions.

## 1. Verified code and evidence

| Candidate | Exact head | Evidence |
|---|---|---|
| PNEU #34 | 5dae30e194865310985105e11487784adc25d530 | Existing combined RC; unchanged |
| PNEU #36 | 9d9bf217ac924796a384c28f384befb83344d5b2 | CI 46524884970: 521 passed, 1 skipped, 4996 assertions; Pint 545 files; NEXUS 086396f clean-install 25/25 including cached explicit identical sender/recipient and omitted-recipient refusal |
| PNEU #38 | 740a03a9598af5aa41d559a945cbe1d96ffcb41b | CI 46527548544: 521 passed, 1 skipped, 4996 assertions; only composer.lock, 18 versions changed, no packages added/removed; Claude reports audit 29 -> 0 (not independently executed by ChatGPT) |
| Rent #42 | 7e958069c89b144edbb830a8604550be83e806a6 | Prior passing checks and OCR CI; review/owner authorization remains |

Keep evidence at exact SHAs. Security upgrades alter runtime dependencies; do not label the 25/25 gate on #36 as executed on #38. Rebuild the integrated release image from its final lock; check runtime marker, boot, strict config-cache audit, key backup/restore paths and representative admin/sales/technician screens. Reuse unaffected results rather than rerun all old rehearsals.

## 2. Railway read-only snapshot

Project lucid-playfulness (8cb69dd8-2bca-41d6-9760-2a5fda1d8de8).

- PNEU environment mouhim: STAGED 117 changes, patch 1749271b-599b-45de-adc9-8c9f46e2b16c. Client Web and Worker source release/pneu-rc-20261125. Web starts /usr/local/bin/entrypoint.sh web and mounts /app/storage/app (1024 MB); Worker starts /usr/local/bin/entrypoint.sh worker, no volume. Migrate has no source currently (must connect to exact approved candidate), start /usr/local/bin/entrypoint.sh php artisan migrate --force, preDeploy empty, restart NEVER, no volume. DB postgres:18. Runtime and migration role values/actual grants not independently verified. Web contains backup/R2 variable names; both Web and Worker have all five Brevo mail variable names. Web retains old SMTP variables; review and remove only when safe, do not use SMTP. Worker has no backup storage variables: verify the scheduler's assigned service and that all backup jobs run where durable files and R2 settings are available.
- Rent production: STAGED 65 changes, patch fdbf3015-c598-4ac5-928c-803f2c449dc9. Rent-Client-App source fix/release-migration-boot-backup-schedule, start npm run start -w server, preDeploy empty, /data 1024 MB. BACKUP_OFFSITE_REQUIRED and BACKUP_RETRY_MINUTES present, old OFFSITE_REQUIRED absent. Runtime has DATABASE_URL, not MIGRATION_DATABASE_URL. Rent-Client-Migrate has no source, start npm run migrate:prod -w server, restart NEVER, no volume, migration credentials separated by variable names. DB postgres:18 with /var/lib/postgresql volume. Connect migration source to approved candidate before operation.
- These are staged-create resources, not running client services. Do not apply whole patches blindly; check actual resolved references, secret configuration and cost headroom, review startup dependencies and ability to sequence services first. Names alone do not prove values, credential validity or DB grants. No legacy deletions.

## 3. Brevo (Railway Hobby)

Owner-created API key is present by variable name on Web; Worker uses reference to Web. Both have MAIL_MAILER, MAIL_FROM_ADDRESS, MAIL_FROM_NAME, BACKUP_NOTIFY_EMAIL and BREVO_API_KEY. Owner explicitly chose the same verified Gmail mailbox for sender and recipient; this is allowed after #36. The connected Brevo account was checked: free plan, sendLimit 300, one active sender, no registered domains. Verify current quota and sender identity again at real test; free-address sender rewriting may occur. Never log or copy the key, never send to customers for rehearsal. The ChatGPT OAuth connection is not proof of application API authentication.

## 4. R2 + alert gate — replacement contract

Legacy pneu/r2-roundtrip-smtp.sh is **historical, DO NOT RUN on Hobby**. Preserve it. Its exit status currently covers machine assertions only, and its manual receipt field is not proof of actual receipt. Do not label a failed backup command as proof that mail was sent. Prepare a Brevo HTTPS successor before running any live test.

Minimum requirements for the successor:
- Explicit owner authorization before any actual R2 object upload or mail send; check existing quota/headroom and avoid paid provisioning. Dedicated client bucket, scoped credentials, unique drill prefix, synthetic data only; never touch existing objects. Isolated disposable database and labeled volumes, no production database access.
- Verify pinned image SHA (label and /app/REVISION), use final lock, assert source/restore distinct, nonempty inventories, full table fingerprints and public/private file SHA-256; fail closed on command failure, archive encryption, prefix mismatch or missing evidence. Keep old successful drill evidence.
- ENV_FILE permission 0600; validate required variable names and values without printing them. No shell tracing, secrets in Git/arguments/logs/results, or raw provider debug. Do not import untrusted proxy CA without review. Real secrets remain in the owner's controlled execution environment. Docker env values may be accessible to privileged operators; do not claim otherwise.
- Use MAIL_MAILER=brevo, BREVO_API_KEY, MAIL_FROM_ADDRESS, MAIL_FROM_NAME, BACKUP_NOTIFY_EMAIL; no SMTP credentials. Verify actual test receipt with unique correlation token and provider event/message ID, record time and redacted evidence; separately simulate invalid key/quota/timeout and check failure/in-app alert without repeatedly sending real mail. API acceptance is not delivery. Machine result and manual receipt result distinct; overall status BLOCKED until both are verified.
- Rent R2 drill: existing rent-car/prod-pg18.sh section 8 with scoped client R2_ENV, verify remote restore and backup retry/alert behaviour. No extra mailer absent a defined requirement.

## 5. Ordered activation — separate approvals

1. Legacy Rent demo and OCR TEST archival WAIVED BY OWNER, not PASSED. No old data migration; no stop/delete/volume removal authorized. Check legally required retention before later retirement.
2. Review #36 then #38; obtain owner authorization to merge into release RC only, retarget #38 after #36 with exact ancestry and inspect diff/CI. Rent #42 likewise only to release RC. No main merge. Recheck no live service auto-deploys from affected RC branches before any push/merge.
3. Record final integrated heads; build exact images and execute impacted gates; independently capture current Composer audit and business UI acceptance on the updated dependencies. Confirm actual R2 restore and alert receipt under separate authorized synthetic rehearsal.
4. Review staged resources and actual startup ordering; migrate services currently disconnected, attach correct source before controlled execution, separate owner/migration/runtime/backup credentials; verify DB privileges, durable mounts, R2 config and scheduler location. Do not assume all-at-once Apply safely provisions roles before web starts. Establish rollback plan and expected monthly cost.
5. Owner authorization for controlled CLIENT activation: DB first, bootstrap minimal roles, run migration job and verify completion, start web and required worker, bootstrap initial owner/manager, remove bootstrap credentials, verify health/schema/revision, verify first scheduled backup and isolated restore, restart without rerunning initialization. No real data until acceptance.
6. Business acceptance: PNEU shop owner approves exact first invoice number, sales/technician/admin screens, accounting and permissions; Rent manager/accountant verifies acceptance checklist. Document independent GO/NO-GO for each application separately.
7. Explicit owner approval for actual use/cutover and separate authorization for retiring redundant staging/demo resources. Avoid simultaneous duplicate services longer than needed; never suspend required backups to save cost.

Open blockers: security audit independent reproduction, integrated runtime image/rehearsal, Brevo successor script and actual mailbox receipt, commercial R2/role grants/restore, exact first invoice number and business acceptance, owner release authorization. No tests rerun or live changes as part of this documentation.
