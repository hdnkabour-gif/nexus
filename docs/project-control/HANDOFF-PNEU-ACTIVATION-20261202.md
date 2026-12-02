# Handoff: PNEU final commercial activation (2026-12-02)

**Evidence:** `release-gate/2026-12-02/PNEU-COMMERCIAL-ACTIVATION.md`.
**Procedure:** `release-gate/2026-12-01/ACTIVATION-PROCEDURE.md`, A.1 updated to `641dcf1`.
**Railway, Cloudflare and GitHub-branch cleanup:** owned by another session (NEXUS PR #44, `docs/project-control/RAILWAY-CLEANUP-20261202.md`). Not duplicated here.

```yaml
schema_version: 1
app_id: "pneu-mouhim"
task_id: "PNEU commercial activation 2026-12-02 (PNEU RC PR #34; NEXUS PR #36/#37)"
agent_role: "executor"
state: "blocked"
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
  - "The drill workflow is active and PR #37 is open: a labelled PR event could run a live drill while secrets exist"
evidence:
  - "DEPLOYMENT_METADATA 2026-12-02: Railway patch 1749271b STAGED; Web/Worker on 641dcf1; Migrate has no source; old SMTP vars still staged on Web; old services on ea55329 unchanged"
  - "HISTORICAL 2026-12-01: Brevo new-IP alerts 22:55:41Z and 23:02:29Z for PNEU-MOUHIM-REST-PRODUCTION; Brevo transactional events (7 days): none; no PNEU-DRILL mail received => earlier e-mail NOT accepted"
  - "HISTORICAL 2026-12-02 00:29:13Z: Brevo alert 'IP autorisées pour l API désactivée' by the account owner; no SMTP change alert"
  - "CI_WORKFLOW: 18 commercial-live-rehearsal runs, logs scanned (counts only) => 0 leaked keys/addresses/headers, secrets masked, 0 artifacts"
reused_evidence:
  - "CI 46764186046 on 641dcf1 (533 passed, 1 skipped)"
  - "Browser check 23/23 on 2437cc2: delta 641dcf1 touches no UI"
  - "Live R2 PASS (OWNER_STATED by coordinator): delta is the S3 adapter it exercised"
not_verified:
  - "Brevo key list, scopes and last use (no agent tool); inventory rebuilt from alerts"
  - "GitHub secret list and commercial-live-drill protection rules (agent proxy HTTP 403)"
  - "Brevo SMTP IP setting (no change alert observed)"
  - "Railway staged variable values (masked by the API)"
next_action: "Owner: create the new Brevo key in Railway PNEU-Client-Web only, delete PNEU-MOUHIM-REST-PRODUCTION and the three GitHub drill secrets; then agents run B.1-B.7 and the single backup:monitor test e-mail"
release: "NOT_APPROVED"
```
