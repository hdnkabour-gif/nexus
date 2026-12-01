# Provider preflight — owner-authorized 2026-12-01

**NOT commercial GO.** Owner authorized synthetic live R2 checks and one actual alert to the owner's mailbox, subject to safe isolation; no purchase, Railway deploy/Apply or main merge.

## Actual provider object-path smoke (Cloudflare control-plane REST)

Both dedicated buckets were confirmed Standard/private (managed public access disabled, no custom domains). Each unique prefix was listed empty before upload; exact object was read back and compared byte-for-byte. Payloads are small base64-encoded AES-256-GCM ciphertexts generated from synthetic records with ephemeral test-only keys (local encrypt/decrypt check before upload, keys discarded). This proves object upload/download through the connected Cloudflare API only; it is NOT the application's S3-credential test, PostgreSQL backup or restore, nor proof of recovery from these ephemeral-key samples.

| Bucket | Object | Bytes | SHA-256 of uploaded base64 object, byte-identical after read | Result |
|---|---|---:|---|---|
| mouhim-client-backups | drill-connector-20261201-6ebde601f8a57a9f/synthetic.aesgcm.b64 | 176 | 0437dec96d1b01ad91e6266193cce49ffe5f15caa11b7e190b77c7c798602db3 | PUT/GET PASS 2026-12-01T15:40:21.687Z |
| fleetora-client-backups | drill-connector-20261201-8afaf5cc1127867c/synthetic.aesgcm.b64 | 180 | dd91df6c986161987dfd6bb7179aacee4a2f1083441a8922ea399894077be4e5 | PUT/GET PASS 2026-12-01T15:40:24.718Z |

Two objects retained; no existing object overwritten or deleted. 356 bytes total. No new subscription, no provisioning. Metered R2 account usage/free-tier headroom not independently confirmed; no zero-cost billing claim.

## Brevo

Connected Brevo account read confirms active free plan, sendLimit 300, relay enabled, one active verified-address sender. No live mail sent; connector has template test actions but no direct transactional email send with application API key. Preserve the one authorized email for the actual application drill. Owner should ensure BREVO_API_KEY is a standard REST API key, not an MCP server key; earlier owner-supplied masked key listing indicated MCP. Never paste the key into chat or Git. Railway OAuth only provides variable names. Do not read or export real secrets. A connector login is not proof of the application's API key.

## Safety delta

Branch prep/live-provider-safety-20261201, based on NEXUS 12e0d98; adds exact bucket pin, owner-confirmed recipient, hard failure gates before R2 upload/restore and mail, explicit empty Docker proxy variables, a closed-loopback-port guard and three synthetic negative cases. Local copied helper tested with PHP lint, closed port, occupied port; hard gate function tested in Bash. Full Docker guard/mock harness not run here (Docker unavailable); prior 25/25 and 38/38 evidence is for 12e0d98, not this new delta. Require targeted validation of changed safety paths before live mode. No full application tests need repeating.

## Next steps

Validate only this safety delta on native Linux Docker using final PNEU RC 2437cc24cbe241398f299abaa1813c7bc2048009 and the current guard/mock scripts, then adopt on the evidence branch. Review exact owner mailbox and real scoped S3 credentials locally in a 0600 env file; confirm quota; run the authorized isolated PNEU R2/Brevo rehearsal and Rent Car section 8 with its dedicated R2 credentials. Separate receipt proof required. No test real email yet. No Railway changes or production data. Do not start services or apply patches before separate authorization.
