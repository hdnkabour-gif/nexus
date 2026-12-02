# Handoff: PNEU final commercial activation (2026-12-02)

**Evidence:** `release-gate/2026-12-02/PNEU-COMMERCIAL-ACTIVATION.md`.
**Procedure:** `release-gate/2026-12-01/ACTIVATION-PROCEDURE.md`, A.1 updated to `641dcf1`.
**Railway, Cloudflare and GitHub-branch cleanup:** owned by another session (NEXUS PR #44, `docs/project-control/RAILWAY-CLEANUP-20261202.md`). Not duplicated here.

```yaml
schema_version: 1
app_id: "pneu-mouhim"
task_id: "PNEU commercial activation 2026-12-02 (PNEU RC PR #34; NEXUS PR #36/#37)"
agent_role: "executor"
state: "blocked"  # on owner key actions; agent work prepared
base_sha: "2437cc24cbe241398f299abaa1813c7bc2048009"
head_sha: "641dcf177b558b6af6417469a992cbb9daa64323"
scope: "Close the Brevo mail blocker, audit keys and drill secrets, prepare ordered activation; no send, no deploy"
source_refs:
  - "https://github.com/hdnkabour-gif/Pneumatiques-MOUHIM/pull/34"
  - "https://github.com/hdnkabour-gif/nexus/pull/37"
related_ids: ["D-47"]
decisions:
  - "OWNER_STATED: modified option A — Brevo API IP allow-listing disabled for API keys only; SMTP protection kept; new minimal REST key stored only in Railway"
  - "OWNER_STATED: do not re-run Flysystem, backup/restore or CI that already passed unless scope or environment changed"
risks:
  - "API allow-listing is off account-wide: every active key works from any IP until the old keys are deleted"
  - "The drill Brevo key and the application R2 keys are in GitHub environment secrets of a public repository until deleted and rotated"
  - "The drill workflow is disabled since 01:13Z (reversible); the secrets and PR #37 remain until the owner deletes the secrets"
evidence:
  - "DEPLOYMENT_METADATA 2026-12-02: Railway patch 1749271b STAGED; Web/Worker on 641dcf1; Migrate has no source; old SMTP vars still staged on Web; old services on ea55329 unchanged"
  - "HISTORICAL 2026-12-01: Brevo new-IP alerts 22:55:41Z and 23:02:29Z for PNEU-MOUHIM-REST-PRODUCTION; Brevo transactional events (7 days): none; no PNEU-DRILL mail received => earlier e-mail NOT accepted"
  - "HISTORICAL 2026-12-02 00:29:13Z: Brevo alert 'IP autorisées pour l API désactivée' by the account owner; no SMTP change alert"
  - "CI_WORKFLOW: 18 commercial-live-rehearsal runs, logs scanned (counts only) => 0 leaked keys/addresses/headers, secrets masked, 0 artifacts"
  - "NAMED_TEST 2026-12-02: PNEU-Client-Migrate bootstrap job (no typed password) 40/40 on PostgreSQL 18 (exact PNEU-Client-DB host pin, placeholder rejection), image 641dcf1, results/railway-client-bootstrap-641dcf1.json"
  - "DEPLOYMENT_METADATA 2026-12-02 01:13Z: commercial-live-rehearsal.yml disabled_manually (reversible)"
  - "DEPLOYMENT_METADATA 2026-12-02 ~01:40Z (cleanup session, read-only): PNEU-Client-DB 130cabbe postgres:18 not deployed; its staged volume pneu-client-pg18 af2b03fb is new and is NOT the pilot volume postgres-volume-j3T7 (Postgres-ekYj); Railway private DNS observed rent-client-db / postgres-ekyj, so the job pins pneu-client-db.railway.internal"
reused_evidence:
  - "CI 46764186046 on 641dcf1 (533 passed, 1 skipped)"
  - "Browser check 23/23 on 2437cc2: delta 641dcf1 touches no UI"
  - "Live R2 PASS (OWNER_STATED by coordinator): delta is the S3 adapter it exercised"
not_verified:
  - "Brevo key list, scopes and last use (no agent tool); inventory rebuilt from alerts"
  - "GitHub secret list and commercial-live-drill protection rules (agent proxy HTTP 403)"
  - "Brevo SMTP IP setting (no change alert observed)"
  - "Railway staged variable values (masked by the API)"
next_action: "Owner: the five key steps (new Brevo key in Railway Web + Worker reference; delete the 3 GitHub drill secrets; new R2 key per bucket, verified before revoking old keys). Then the agent stages ACTIVATION-RUNBOOK section 2, runs B.1-B.7 and the single backup:monitor e-mail; then close PR #37"
release: "NOT_APPROVED"
```

## Coordination (2026-12-02, owner decision to avoid duplicate work)
| Session | Owns |
|---|---|
| Railway cleanup session (NEXUS PR #44) | Railway and Cloudflare cleanup; the 48-hour usage re-measurement; review and archiving of unmerged branches; the registry and docs data in #44 |
| This session (PNEU activation) | PNEU activation (PR #45); isolation and closure of the live-drill path (#37); the display and probe code fix (PR #46, stacked on #44) |

**Owner cleanup decisions (relayed to the cleanup session):**
- keep all 2M resources untouched;
- NEXORA Demo and AMANZINE Staging stay stopped, with no data deletion;
- keep the merged branches, volumes and buckets;
- archive (do not delete) the unmerged branches;
- keep Fleetora Legacy + OCR and all PNEU resources until handover.

**Merge order (no conflicting deploys):**
1. #43 (V4.1 → `main`);
2. then #44 (retarget to `main`);
3. then #46 (retarget to `main`).

#45 (docs / release-gate only) is independent. Every merge to `main` deploys nexus-web, so merge one at a time and only with release authorization.

**Heads on 2026-12-02:**
- #43 `6429403` ✅ 3/3;
- #44 `04f0a98` ✅ 3/3;
- #45 (see branch head);
- #46 `ede8e01` (CI running at push).

Scans of the four diffs (counts only) found no keys, personal e-mail addresses, database URLs, R2 account endpoints or secret assignments. The only IPv4 values are loopback addresses in test harnesses.
