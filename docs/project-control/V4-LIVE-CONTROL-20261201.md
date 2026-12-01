# V4 Live Control Center — release checkpoint (2026-12-01 UTC)

Owner authorization: read-only monitoring and evidence, updated portfolio, cost monitoring, scheduled recovery and knowledge sync; no paid plan changes or access to customer records.

## Delivered in V4.1 candidate
- Eight app profiles, ten allowlisted HTTP targets. Preserve old Fleetora separately from commercial URL and label Tijara as staging. Main SHA observations are snapshots, not deployed-version attestations.
- Dated scoped recovery proofs and links for PNEU, Fleetora and NEXUS. PNEU email not proven, Fleetora evidence is isolated synthetic data, NEXUS backup was pre-V3 and ACL replay excluded. Do not claim current live integrity from a dated recovery.
- Public GitHub metadata on demand, shared quota, no writes, no redirect, private repositories require dedicated limited credential. Existing task list retained and expanded to 22 references.
- Resource inventory from ten owner-authorized environments: provisioned volume capacity and service counts only. Not current usage or billing. Costs remain unknown until a separately verified billing reader is available.
- Railway metadata adapter remains disabled unless a truly read-only credential is provisioned. Prefer OAuth project:viewer scope for selected owner-managed projects; do not install a full-access account/workspace/project token merely because our code sends read-only queries. No 2M operational monitoring or provider query without employer authorization.

## Railway schedule changes (applied)
- NEXUS-Backup daily 02:00 UTC, existing tested one-shot encrypted backup/isolated restore job at b06925680351d18dd730ed173685497a5e777db8. No subscription upgrade or automatic deletion of archives.
- NEXUS-Knowledge-Sync daily 03:30 UTC, initial source 023535ce154499313b9b5596042868be45a170f2, dedicated limited DB role via existing runtime URL reference. Build SUCCESS; next scheduled receipt still needs verification.
- Public HTTP probe remains every 15 minutes. After candidate CI, update web, probes and sync together, preserving commands, database roles, existing secrets and schedules. No schema migration for this increment.

## Pending
- V4.1 exact-head CI and deployment health checks, authenticated UI acceptance.
- GitHub fine-grained read credential for private repository metadata (only selected repositories); Railway viewer scope and actual scoped API query proof. Do not send secrets through chat. Direct connector sessions do not transfer into deployed application.
- True usage/billing monitoring, automated evidence ingestion, alerting, backup retention policy, recovery of current V3 including roles, AI integration. No fabricated costs or live connection statuses.
- PNEU staged RC 641dcf1, patch 119 non-destructive. R2 restore proof already established; Brevo 401/new-IP notices, no matching received PNEU-DRILL email. Confirm actual provider delivery logs and authorized egress before another send. Do not repeat successful R2 drill.
- Fleetora production a7d05d6: storage health ok, schema 20/20, owner acceptance using synthetic data remains required. Legacy services and data kept.

References: https://github.com/hdnkabour-gif/nexus/pull/43 ; https://github.com/hdnkabour-gif/nexus/actions/runs/46764340866 ; https://github.com/hdnkabour-gif/nexus/actions/runs/46752162920 ; https://github.com/hdnkabour-gif/nexus/pull/25#issuecomment-7329348542 .
