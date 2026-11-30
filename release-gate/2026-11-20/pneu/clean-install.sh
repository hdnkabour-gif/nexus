#!/usr/bin/env bash
# PNEU clean-install proof (fail-closed). Usage: IMG=local/pneu-rc:162fe24 ./clean-install.sh [result.json]
# A brand-new customer installation must start with NO business data: no customer, product,
# stock, sale, invoice, payment, cash day, transfer or demo user. Reference data (roles,
# permissions, sites, categories, catalogues) must be present, demo seeding must be refused in
# production, and a redeploy (restart) must not add anything.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
IMG="${IMG:?set IMG}"; OUT="${1:-$WORK/clean-install-result.json}"
trap cleanup EXIT
make_env
# Since PNEU 2084f76 (Pneumatiques-MOUHIM#36) the strict go-live audit also requires that backup alert
# e-mails can leave: MAIL_MAILER=log is refused. The CLIENT uses the Brevo HTTPS mailer, so the rehearsal
# gets the same shape with a random SYNTHETIC key. The network is --internal (no route out): nothing can
# be sent. GATE_MAIL=log keeps the former configuration.
if [ "${GATE_MAIL:-brevo}" = brevo ]; then
  sed -i 's/^MAIL_MAILER=log$/MAIL_MAILER=brevo/' "$WORK/app.env"
  # Same address as sender and backup recipient, set explicitly: the owner's CLIENT shape (synthetic address).
  printf 'BREVO_API_KEY=synthetic-%s\nMAIL_FROM_ADDRESS=alertes@pneu-mouhim.ma\nBACKUP_NOTIFY_EMAIL=alertes@pneu-mouhim.ma\n' "$(openssl rand -hex 16)" >> "$WORK/app.env"
fi
fresh_db
start_app "$IMG"
SQL() { docker exec "$DBC" psql -U mouhim_rc -d mouhim_rc -tAc "$1"; }

BUSINESS="customers customer_vehicles products stock_levels stock_movements tyre_lots sales sale_lines payments payment_allocations issued_invoice_documents cash_days expenses transfers transfer_lines approval_requests customer_opening_balances"
count_business() { local t n out=""; for t in $BUSINESS; do
  n="$(SQL "select count(*) from information_schema.tables where table_schema='public' and table_name='$t'")"
  [ "$n" = 1 ] || die "expected business table missing: $t"; out="$out $t=$(SQL "select count(*) from \"$t\"")"; done; echo "${out# }"; }
zeroes() { local t out=""; for t in $BUSINESS; do out="$out $t=0"; done; echo "${out# }"; }

assert_eq "business tables empty after install" "$(count_business)" "$(zeroes)"
assert_eq "only the owner account exists" "$(SQL "select string_agg(email, ',') from users")" "owner.rc@example.test"
assert_eq "owner has the owner role" "$(SQL "select count(*) from model_has_roles mr join roles r on r.id=mr.role_id join users u on u.id=mr.model_id where u.email='owner.rc@example.test' and r.name='owner'")" "1"
assert_eq "three sites (DEP, M01, M02)" "$(SQL "select string_agg(code, ',' order by code) from sites")" "DEP,M01,M02"
REF="$(SQL "select (select count(*) from roles)||'/'||(select count(*) from permissions)||'/'||(select count(*) from categories)||'/'||(select count(*) from tyre_catalogue_references)")"
assert_eq "reference data present (roles/permissions/categories/tyre catalogue all > 0)" "$(python3 -c 'import sys; print(all(int(x)>0 for x in sys.argv[1].split("/")))' "$REF")" "True"

AUDIT=0; docker exec "$WEB" php artisan app:go-live-audit --strict > "$WORK/audit.out" 2>&1 || AUDIT=$?
if grep -q 'Invoice numbering approval:' "$WORK/audit.out"; then
  # #20: a fresh install is NOT ready until the owner approves the first invoice number; then it is.
  assert_eq "go-live audit --strict refuses a fresh install before the numbering approval" "$([ "$AUDIT" -ne 0 ] && grep -c 'Invoice numbering approval: FAIL' "$WORK/audit.out")" "1"
  run_php "$WEB" approve-numbering.php "$WORK/approve.out"
  AUDIT=0; docker exec "$WEB" php artisan app:go-live-audit --strict > "$WORK/audit2.out" 2>&1 || AUDIT=$?
  assert_eq "go-live audit --strict passes once the owner approved the numbering" "$AUDIT" "0"
  assert_eq "private documents storage reported PASS" "$(grep -c 'Private documents storage: PASS' "$WORK/audit2.out")" "1"
  if grep -q 'Backup alert e-mail:' "$WORK/audit2.out"; then
    assert_eq "backup alert e-mail reported PASS (Brevo HTTPS shape, synthetic key)" "$(grep -c 'Backup alert e-mail: PASS' "$WORK/audit2.out")" "1"
    # Configuration cache (review of f5713f3): the image caches its configuration at boot, so the decision
    # must come from the cached values. Re-cache without, then with, BACKUP_NOTIFY_EMAIL.
    assert_eq "configuration is cached in the running web container" "$(docker exec "$WEB" sh -c 'test -f bootstrap/cache/config.php && echo cached')" "cached"
    MISS=0; docker exec "$WEB" sh -c 'BACKUP_NOTIFY_EMAIL= php artisan config:cache >/dev/null && php artisan app:go-live-audit --strict' > "$WORK/audit3.out" 2>&1 || MISS=$?
    assert_eq "re-cached without BACKUP_NOTIFY_EMAIL: strict audit refuses and names it" "$([ "$MISS" -ne 0 ] && grep -c 'BACKUP_NOTIFY_EMAIL is not set' "$WORK/audit3.out")" "1"
    BACK=0; docker exec "$WEB" sh -c 'php artisan config:cache >/dev/null && php artisan app:go-live-audit --strict' > "$WORK/audit4.out" 2>&1 || BACK=$?
    assert_eq "re-cached with BACKUP_NOTIFY_EMAIL equal to the sender: strict audit passes" "$BACK" "0"
    assert_eq "the synthetic Brevo key is never printed by the audit" "$(cat "$WORK"/audit*.out | grep -c 'synthetic-' || true)" "0"
  fi
else
  assert_eq "go-live audit --strict passes on a fresh install" "$AUDIT" "0"
fi

DEMO=0; docker exec "$WEB" php artisan db:seed --class=DemoSeeder --force > "$WORK/demo.out" 2>&1 || DEMO=$?
assert_eq "DemoSeeder refused in production (non-zero exit)" "$([ "$DEMO" -ne 0 ] && echo refused || echo ran)" "refused"
STG=0; docker exec "$WEB" php artisan app:staging-demo-data --force > "$WORK/staging.out" 2>&1 || STG=$?
assert_eq "staging demo data refused in production (non-zero exit)" "$([ "$STG" -ne 0 ] && echo refused || echo ran)" "refused"
assert_eq "DemoSeeder refusal is the production guard" "$(grep -c 'DemoSeeder.php' "$WORK/demo.out" | sed 's/[1-9][0-9]*/yes/')" "yes"
assert_eq "staging refusal is the staging-project guard" "$(grep -c '^Refused: This is not the PNEU MOUHIM Staging project' "$WORK/staging.out")" "1"
assert_eq "business tables still empty after the refused demo commands" "$(count_business)" "$(zeroes)"

REF_BEFORE="$REF"
start_app "$IMG"                                    # a redeploy: the entrypoint runs migrate + seed again
assert_eq "business tables still empty after a redeploy" "$(count_business)" "$(zeroes)"
assert_eq "still only the owner after a redeploy" "$(SQL "select string_agg(email, ',') from users")" "owner.rc@example.test"
assert_eq "reference counts unchanged by a redeploy" "$(SQL "select (select count(*) from roles)||'/'||(select count(*) from permissions)||'/'||(select count(*) from categories)||'/'||(select count(*) from tyre_catalogue_references)")" "$REF_BEFORE"

write_result "$OUT" "pneu-clean-install" "$(python3 -c 'import json,sys; print(json.dumps({"image_revision":sys.argv[1],"reference_counts_roles_permissions_categories_tyrecatalogue":sys.argv[2],"go_live_audit_exit":int(sys.argv[3]),"demo_seeder_exit":int(sys.argv[4]),"staging_demo_exit":int(sys.argv[5])}))' "$(docker exec "$WEB" cat /app/REVISION)" "$REF" "$AUDIT" "$DEMO" "$STG")"
[ "$FAILED" = 0 ] || die "clean-install assertions failed (see $OUT)"
