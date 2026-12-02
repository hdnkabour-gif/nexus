#!/usr/bin/env bash
# Prints the exact Railway start command of PNEU-Client-Migrate: the reviewed bootstrap job, embedded
# as base64 (same packaging as the deployed Fleetora client job). No secret is involved.
# Usage: ./railway-start-command.sh            -> the command
#        ./railway-start-command.sh --sha256   -> sha256 of the embedded PHP file (record it in NEXUS)
set -euo pipefail
F="$(dirname "$0")/railway-client-bootstrap.php"
if [ "${1:-}" = "--sha256" ]; then sha256sum "$F" | cut -d' ' -f1; exit 0; fi
B64=$(base64 -w0 "$F")
printf "sh -ec 'printf %%s %s | base64 -d > /tmp/pneu-client-bootstrap.php && exec php /tmp/pneu-client-bootstrap.php'\n" "$B64"
