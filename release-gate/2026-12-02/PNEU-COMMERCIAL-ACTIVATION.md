# PNEU commercial activation: mail blocker status, key and secret audit, remaining owner actions (2026-12-02)

**Observed:** 2026-12-02, between 00:45 and 01:30 UTC, by Claude Code (executor).
**Method:** read-only. No e-mail was sent, nothing was changed on Railway or Brevo, and no secret value was read or exported.
**Sources:**
- Brevo: security alerts in the owner's mailbox, and the transactional event report via the Brevo connector;
- Railway: GraphQL, which returns names only (staged values come back masked);
- GitHub: REST for runs, jobs, logs and artifacts.

This repository is public. Owner addresses, owner IP addresses and key fragments are therefore left out.

## 1. The earlier drill e-mail was NOT accepted (settled)
| Evidence | Observation |
|---|---|
| GitHub runs of `commercial-live-rehearsal.yml` | `46764340866` (22:53 UTC, job `pneu` failure, 37/39) and `46765872914` (23:02 UTC, failure) |
| Brevo security alert "Vérifier une nouvelle IP" | 2026-12-01 **22:55:41Z** and **23:02:29Z**. Each names the API key `PNEU-MOUHIM-REST-PRODUCTION`, used from a GitHub-hosted runner (US) that was not allow-listed. This is Brevo's 401 path |
| Brevo transactional event report (last 7 days) | **No event at all**. No message was requested, accepted or delivered |
| Owner mailbox | No message carrying a `PNEU-DRILL-` token |

**Conclusion:**
- the one authorized real e-mail is still **unused**;
- nothing was resent.

## 2. Brevo API IP restriction: disabled by the owner, SMTP untouched
- **Brevo alert "Un changement critique pour la sécurité":**
  - change: "La fonctionnalité IP autorisées pour l'API a été désactivée";
  - when: **2026-12-02 00:29:13 UTC**;
  - who: the account owner.
- **SMTP:**
  - no alert reports any change to SMTP keys or SMTP IP settings;
  - Brevo marked the only SMTP key inactive (unused) on 2026-11-01.
  - SMTP protection is therefore **unchanged as far as observable**. Agents cannot read the security settings page.
- **Consequence:** **every** active API key of the account now works from any IP. The rotation in §3 is therefore urgent, above all for the key that also sits in a GitHub secret.

## 3. Brevo API key inventory
**How it was built:** from Brevo's own creation and deletion alerts. Names only.

**Limits:**
- agents have no Brevo tool that lists keys, their scopes or their last use;
- a key created before Brevo sent such alerts would be missing.

**The owner confirms in Brevo → SMTP & API → API keys.**

| Key name | Created (UTC) | Known use | Action |
|---|---|---|---|
| `PNEU-MOUHIM-REST-PRODUCTION` | 2026-12-01 19:13 (an earlier key with the same name, created 16:19, was deleted 19:12) | The drill key. It is inside GitHub environment secret `PNEU_DRILL_ENV`, and probably the current staged `BREVO_API_KEY` | **Delete** once the new key (§6 step 1) is in Railway |
| `PNEU-MOUHIM-PRODUCTION` | 2026-11-30 18:39 | Unknown. Earlier identified as the wrong key type for the app | Owner: check last use; delete if unused |
| `Mouhim` | 2026-11-30 18:26 | Unknown. Possibly the key behind the Brevo connector used by agents | Owner: check last use. Deleting the connector's key disconnects the agents' read access, which is acceptable |
| `AMANZINE` | 2026-08-02 17:24 (a first one was deleted 17:24) | The AMANZINE application integrates Brevo (code) | Keep until AMANZINE's dependency is checked; then rotate |
| SMTP key `AMANZINE` | 2026-08-02 | Inactive since 2026-11-01 | Leave (SMTP protection unchanged) |

**Plan:** the account is on the free plan, with a 300-message daily limit. The single verified sender is the owner's own free-mail address, and Brevo may rewrite such senders. This is acceptable for internal alerts only.

## 4. Railway: PNEU client patch (observed; names only)
**Environment:** `mouhim `. Staged patch `1749271b`, status **STAGED**, last updated 2026-12-01 23:02:41 UTC. Nothing has been created or deployed yet.

| Service | Observation | Procedure step still open |
|---|---|---|
| `PNEU-Client-Web` `05b0690b` | Source `release/pneu-rc-20261125` @ **`641dcf1`**; `entrypoint.sh web`; volume on `/app/storage/app`. **The old SMTP variables are still present:** `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD`, `MAIL_SCHEME` | B.5: remove them. Replace `BREVO_API_KEY` with the new key |
| `PNEU-Client-Worker` `e9b0e600` | Same commit; `entrypoint.sh worker`; carries its own `BREVO_API_KEY` | Set it to the reference `${{PNEU-Client-Web.BREVO_API_KEY}}`, so the key is typed once |
| `PNEU-Client-Migrate` `cd88a2d1` | **No source**; start command `migrate --force`; restart NEVER | B.1: connect it to `641dcf1` |
| `PNEU-Client-DB` `130cabbe` | `postgres:18`, volume. Carries `MIGRATION_ROLE_*` and `APP_RUNTIME_ROLE_*` variables | `postgres:18` does not create roles from these. B.3 must still be run |

**Old version, kept:** `Pneumatiques-MOUHIM` and `PNEU-MOUHIM-Worker` (`main` @ `ea55329`, deployed 2026-11-17) and `Postgres-ekYj`, all unchanged.

## 5. Release candidate: evidence reused, not re-run
- **`641dcf1`** is `2437cc2` plus PR #40 (`CompatibleS3Adapter`): 3 files, no UI, **no migration since `5dae30e`**.
- CI `46764186046` ✅: 533 passed, 1 skipped.
- **Reused because the delta does not touch these areas:**
  - browser check 23/23 (`2437cc2`);
  - clean install and the drill gates;
  - Flysystem, backup and restore (owner instruction: do not re-run);
  - live R2 round trip PASS (reported by the owner's coordinator; evidence class OWNER_STATED).

## 6. GitHub: temporary drill secrets
**Logs and artifacts (verified):**
- the logs of **all 18 runs** of `commercial-live-rehearsal.yml` were downloaded and scanned (counts only), then deleted:
  - 0 Brevo API keys and 0 SMTP keys;
  - 0 secret-shaped 64-hex values and 0 e-mail addresses;
  - 0 `NAME=value` lines for secret variables, and 0 `api-key` or `Authorization` headers;
- the secret inputs appear only as `***` (`PROVIDER_ENV`, `OWNER_DRILL_MAILBOX`);
- **0 artifacts** in all 18 runs;
- the only identifier printed is the Cloudflare account id in the R2 endpoint line. It is hard-coded in the public workflow file and is not a credential.

**Not verifiable by agents:**
- the secret list;
- the `commercial-live-drill` environment protection rules.

The GitHub API paths for secrets and environments are refused by the agent proxy (HTTP 403).

**Secrets used by the workflow:**
- `PNEU_DRILL_ENV` (12 lines: R2 application key + Brevo key + archive password);
- `DRILL_OWNER_MAILBOX`;
- `RENT_DRILL_ENV` (Fleetora R2 key).

**Open trigger:**
- the workflow is active, and draft PR #37 is still open;
- while the secrets exist, an owner-labelled pull-request event could run a live drill again.

## 7. Remaining real blockers: owner actions, in this order
1. **Brevo: new key.**
   - Create a **new** API key, e.g. `PNEU-MOUHIM-RAILWAY-20261202`, with the narrowest scope the screen offers (transactional e-mail sending only, if available).
   - Paste it **only** into Railway → `mouhim ` → `PNEU-Client-Web` → `BREVO_API_KEY` (replace the value).
   - Set `PNEU-Client-Worker` → `BREVO_API_KEY` = `${{PNEU-Client-Web.BREVO_API_KEY}}`.
   - Then **delete `PNEU-MOUHIM-REST-PRODUCTION`**, and the unused keys from §3.
2. **GitHub:**
   - `nexus` → Settings → Environments → `commercial-live-drill`: record the protection rules (required reviewer, deployment branches);
   - **delete** `PNEU_DRILL_ENV`, `DRILL_OWNER_MAILBOX` and `RENT_DRILL_ENV`;
   - close draft PR #37, which stays recorded.
3. **Cloudflare R2: rotation, without breaking backups.**
   - **PNEU:**
     - create a new token (Object Read & Write, `mouhim-client-backups` only);
     - put it in `PNEU-Client-Web` `BACKUP_S3_KEY` / `BACKUP_S3_SECRET`;
     - revoke the old one.
     - No PNEU client backup runs yet, so nothing can break.
   - **Fleetora (already serving):**
     - first put a new token (`fleetora-client-backups` only) in `Rent-Client-App` `OFFSITE_S3_*`;
     - restart, and verify that the next backup shows `offsite_ok`;
     - **only then** revoke the old key.
   - The Cloudflare token available to agents is invalid, so this is an owner action.
4. **Activation** (`2026-12-01/ACTIVATION-PROCEDURE.md` B.1–B.7):
   - B.1 Migrate source;
   - B.2 DB only;
   - B.3 roles with `\password` in the owner's `railway ssh`;
   - B.4 migration job;
   - B.5 Web, without the old SMTP variables;
   - B.6 Worker;
   - B.7 checks.

   Agents can carry out every step that does not require typing a secret, once the owner says so.

## 8. The single real test e-mail from the Railway environment
**When:** after §7 step 1 and B.1–B.7, **before the first 02:00 backup exists**. Web starts with `RUN_SCHEDULER=false`; it is enabled only after this e-mail is accepted and received (runbook B.7b).

**Run, in a `railway ssh` shell on `PNEU-Client-Web`:**
```bash
php artisan backup:monitor
```

**Why it sends exactly one alert:**
- with no backup yet, the `MaximumAgeInDays` health check fails, so Spatie raises `UnhealthyBackupWasFound`;
- that notification is mapped to `mail` only. Spatie's notifications are not queued, so it is sent synchronously;
- it goes through the production Brevo HTTPS transport to `BACKUP_NOTIFY_EMAIL`;
- `monitor_backups` has one destination (`BACKUP_DISK`), so there is **exactly one** e-mail.

**Do not run it after a backup exists:** the monitor is then healthy and sends nothing, so the test would need another path.

**Verification (agents, read-only):**
- the Brevo transactional event report shows `requests` and `delivered` with the message id;
- the mailbox shows the alert;
- record both here.

**Then:** B.8 owner bootstrap (2FA, exact first invoice number), B.9 first scheduled backup and isolated restore, and B.10 restart check.

## 9. Second pass (2026-12-02, after the owner's decisions)
- **Live-drill path isolated.**
  - Workflow `commercial-live-rehearsal.yml` set to **disabled_manually** at 01:13 UTC. This is reversible; no run can start.
  - Its need is over:
    - R2 for PNEU and Rent passed earlier (the `rent` job succeeded once);
    - the PNEU mail proof moves to Railway (§8).
  - Draft PR #37 stays open until the owner deletes the three environment secrets. Then it is closed, per the owner's order.
- **The manual `\password` step is replaced by a job that needs no typed password.**
  - It is modeled on the deployed Fleetora job.
  - Files:
    - `pneu/railway-client-bootstrap.php` (sha256 `0c11b3fc…72ab7`);
    - `pneu/railway-start-command.sh`;
    - `pneu/test-railway-client-bootstrap.sh`.
  - Rehearsal **40/40** on PostgreSQL 18. It adds an exact host pin to `pneu-client-db.railway.internal` and refuses placeholder, unrendered-reference and low-variety passwords with image `641dcf1` (`pneu/results/railway-client-bootstrap-641dcf1.json`).
  - The exact service configuration and the order are in `pneu/ACTIVATION-RUNBOOK.md`.
- **Railway staged patch not touched.** The owner is editing the same patch (keys). The agent stages §2 of the runbook in one merge after the owner's five key steps.
- **Owner key steps still open: 0/5.**
  1. New Brevo key;
  2. Key into Railway Web, with the Worker reference;
  3. Delete the 3 GitHub drill secrets;
  4. New R2 keys, one per bucket;
  5. Verify the new keys **before** revoking any old R2 key. If one old R2 key is shared by PNEU and Fleetora, revoke it only after both apps pass with their replacement keys.
