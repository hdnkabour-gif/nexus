# Railway / Cloudflare / GitHub cleanup — 2026-12-02 (UTC)

Owner authorization (2026-12-02): audit and safe stop only. No deletion of any service, database, volume, bucket, repository or API key without a separate per-item approval. No paid plan change. PNEU kept until the commercial release; Fleetora Legacy and Fleetora OCR Staging deferred until commercial acceptance.

Evidence class: DEPLOYMENT_METADATA + RUNTIME_SMOKE (HTTP status only). Costs are ESTIMATES from Railway memory metrics, not an invoice. Related: V4-LIVE-CONTROL-20261201.md, PR #43, registry/resource-inventory.v1.json.

## 1. Live inventory (corrects earlier "28 services / 10 environments / 56.12 GB")
- 9 projects, 14 environments, 33 service instances (8 databases, 3 cron jobs, 3 migrate/one-shot).
- Volumes: 20, provisioned ≈ 67.6 GB, **used ≈ 2.25 GB**. Railway bills volumes on usage, so volume deletion saves almost nothing; RAM is the main cost driver.
- Average memory 2026-11-25 → 2026-12-02: **≈ 2.55 GB** across all services (≈ $25/month at Railway's memory rate, estimate).

## 2. Decisions

| Resource | Decision | Evidence |
|---|---|---|
| NEXUS (web, DB, Backup, Migrate, Knowledge-Sync, Public-Probes) | KEEP | production; Migrate holds runtime connection variables |
| Fleetora Commercial (Rent-Client-App, Rent-Client-Migrate, Rent-Client-DB) | KEEP | uses rent-client-db; deployed a7d05d65 |
| Fleetora Legacy (rent-car-app `jmr-luxe-car` + lucid `Postgres`) | KEEP — deferred | owner: wait for commercial acceptance |
| Fleetora OCR Staging | KEEP — deferred | same |
| PNEU (lucid `mouhim` env + PNEU MOUHIM - STAGING) | KEEP | owner: until commercial release |
| TIJARA OS Staging, ALLOSERVIX | KEEP | active |
| AMANZINE prod (`balanced-growth` + Postgres, env Amanzine) | KEEP | amanzine.up.railway.app 200 |
| **NEXORA Demo** (`nexora-web-demo`) | **STOPPED** | no DB, no inbound refs, last deploy 2026-11-15, last CI 2026-11-15, no open PRs |
| **AMANZINE Staging** (`amanzine-staging` + `Postgres-rqCO`) | **STOPPED** | only mutual references; prod env isolated; last deploy 2026-11-16 |
| 2M Tech-Platform copies: `overflowing-vision` (Tech-Platform- + Postgres), `TECH PLATFORM` env (amanzine2 + Postgres-E8M4), `AMANZINE` service in spectacular-victory/production | **NOT STOPPED — BLOCKED** | source repo is the 2M employer platform; two run current main 924aa502 (not provably old); NEXUS policy requires employer authorization. ≈0.47 GB RAM. Needs owner + employer decision |

Stop method: Railway `deploymentRemove` on the active deployment. Service, variables, volumes and data are kept. Recovery IDs, branch and SHA: `cleanup-20261202/railway-stops.json`.

## 3. Post-stop verification (2026-12-02)
HTTP after the stop: NEXUS 307, alloservix.ma 302, Fleetora commercial 200, Fleetora legacy 200, PNEU pilot 302, PNEU staging 302, TIJARA 302, AMANZINE prod 200, OCR staging 200. Stopped targets return 404. AMANZINE prod deployment still SUCCESS.
Note: public probes classify status < 500 as `reachable`, so the two stopped targets will show "reachable/404". The probe registry was not edited (no count changes to hide drift); a follow-up should add an explicit `stopped` target state.

### Registry state taxonomy (follow-up, same PR)
`registry/resource-inventory.v1.json` now records per service `state` (ACTIVE / SCHEDULED / STOPPED / FAILED / UNKNOWN) and `kind` (web / database / job / cron / worker). `successful` counts only ACTIVE + SCHEDULED at observation time (was: past successful deployments). An HTTP 404 from a STOPPED service must not be displayed as healthy; the display/probe code fix is owned by the PNEU-activation session as a separate PR stacked on this one (coordination 2026-12-02), not in this PR.

## 4. Before / after (estimate)
| | Avg memory | Est. monthly RAM |
|---|---|---|
| Before | 2.55 GB | ≈ $25.5 |
| Stopped (nexora 0.050 + amanzine-staging 0.078 + Postgres-rqCO 0.055) | −0.18 GB | ≈ −$1.8 |
| After | ≈ 2.37 GB | ≈ $23.7 |
Re-measure after 48 h with the metrics query before claiming savings. If 2M copies are later stopped: further −0.47 GB. Fleetora Legacy + OCR when accepted: further −0.27 GB.

## 5. Cloudflare R2
Six buckets, all accounted for: mouhim, mouhim-client-backups, mouhim-staging, fleetora-client-backups, fleetora-archive, nexus-backups. No orphan bucket. Object sizes, lifecycle rules and API tokens NOT audited (connector lacks those endpoints) — UNKNOWN, not clean.

## 6. GitHub
Full list: `cleanup-20261202/github-branches.json`. Rule: keep default, Railway-linked and open-PR heads.
| Repo | delete-candidate (merged) | archive-review (unmerged, stale) | keep |
|---|---|---|---|
| nexus | 4 | 0 | 29 |
| rent-car-app | 31 | 4 | 16 |
| Pneumatiques-MOUHIM | 15 | 7 | 23 |
| Alloservix | 14 | 17 | 5 |
| tijara-os | 3 | 10 | 8 |
| Nexora | 0 | 3 | 1 |
| Tech-Platform- (2M, employer) | 135 | 5 | 24 |
amanzine2: branch names only (API access not granted to this session). Actions artifacts not audited. Nothing deleted.

## 7. Final-deletion list — PENDING OWNER APPROVAL (nothing executed)
1. Railway volume `postgres-volume-_r1b` (spectacular-victory/production, 0.7 MB, unattached) — owner said keep for now.
2. After an observation period: NEXORA Demo service; AMANZINE Staging service, `Postgres-rqCO` and volumes `postgres-volume` (193 MB) + `amanzine-staging-volume` (91 MB) — archive DB dump to R2 first.
3. Merged branches not linked to Railway or open PRs (owner-owned repos: 67).
4. Not proposed: `mouhim-release-recovery-db` (recovery data), any R2 bucket, any 2M resource, any API key.

## Handoff
```yaml
schema_version: 1
app_id: "nexus"
task_id: "V4 cost cleanup 2026-12-02"
agent_role: "executor"
state: "review_requested"
base_sha: "64294038 (feat/v4-live-control-20261201)"
scope: "Railway/R2/GitHub audit; stop NEXORA Demo and AMANZINE Staging; inventory refresh"
not_verified: ["48h post-stop memory", "R2 object sizes/lifecycle/tokens", "amanzine2 CI", "billing invoice"]
next_action: "Owner decides on 2M copies and the final-deletion list; re-measure memory on 2026-12-04"
release: "NOT_APPROVED"
```
