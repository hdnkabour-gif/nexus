#!/usr/bin/env bash
# PNEU representative UI check on the integrated release image (fail-closed). NEXUS #25, 2026-12-01.
# Usage: IMG=local/pneu-rc:<sha> ./ui-check.sh [result.json]
# After the Filament 5.12.1 / Livewire 4.4.9 upgrade (#38): a real browser (Playwright Chromium on the
# host) drives the admin panel (owner), the sale screen and the workshop board (seller at M01) of the
# running image (the owner, without 2FA, must be sent to the profile page: D-47; Filament tables and
# forms are driven as the site manager), then the database is checked. Isolation as in the other PNEU gates: the app and its
# database sit on an --internal network; a small TCP forwarder (joined to that network and published on
# 127.0.0.1 only) lets the browser in; the app itself has no route out. Synthetic data only.
UI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$UI_DIR/../../2026-11-20/pneu/lib.sh"
IMG="${IMG:?set IMG}"; OUT="${1:-$WORK/ui-check-result.json}"; FWD=pneu-ui-fwd; PUB=pneu-ui-pub
need node
# UI_LOG_DIR (optional, outside Git): keep the web container log for diagnosis before everything is removed.
trap '[ -n "${UI_LOG_DIR:-}" ] && docker logs "$WEB" > "$UI_LOG_DIR/web.log" 2>&1; cleanup; docker rm -f "$FWD" >/dev/null 2>&1 || true; docker network rm "$PUB" >/dev/null 2>&1 || true' EXIT
make_env
# The CLIENT mail shape (synthetic key; nothing can leave the --internal network).
sed -i 's/^MAIL_MAILER=log$/MAIL_MAILER=brevo/' "$WORK/app.env"
printf 'BREVO_API_KEY=synthetic-%s\nMAIL_FROM_ADDRESS=alertes@pneu-mouhim.ma\nBACKUP_NOTIFY_EMAIL=alertes@pneu-mouhim.ma\n' "$(openssl rand -hex 16)" >> "$WORK/app.env"
fresh_db
start_app "$IMG"
SQL() { docker exec "$DBC" psql -U mouhim_rc -d mouhim_rc -tAc "$1"; }

UI_USER_PASSWORD="Ui-$(openssl rand -hex 12)-Aa9!"; export UI_USER_PASSWORD
docker cp "$UI_DIR/ui-seed.php" "$WEB:/tmp/ui-seed.php" >/dev/null
docker exec -e UI_USER_PASSWORD "$WEB" php /tmp/ui-seed.php > "$WORK/seed.json" || die "ui-seed.php failed"
J() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$WORK/seed.json" "$1"; }

docker network create "$PUB" >/dev/null
PORT="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')"
docker run -d --name "$FWD" --network "$PUB" -p "127.0.0.1:$PORT:9000" --entrypoint node node:22-bookworm-slim -e \
  "const n=require('net');n.createServer(c=>{const u=n.connect(8080,'$WEB');c.pipe(u);u.pipe(c);u.on('error',()=>c.destroy());c.on('error',()=>u.destroy());}).listen(9000)" >/dev/null
docker network connect "$NET" "$FWD"
for i in $(seq 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/admin/login")" = 200 ] && break; sleep 1; done
assert_eq "web container has no route out (internal network only)" "$(docker inspect -f '{{len .NetworkSettings.Networks}}' "$WEB")/$(docker network inspect -f '{{.Internal}}' "$NET")" "1/true"

UI_OWNER_EMAIL="$(grep '^OWNER_EMAIL=' "$WORK/app.env" | cut -d= -f2-)"; UI_OWNER_PASSWORD="$(grep '^OWNER_PASSWORD=' "$WORK/app.env" | cut -d= -f2-)"
UI_TYRE_ID="$(J tyre)"; UI_SERVICE_ID="$(J service)"
export UI_OWNER_EMAIL UI_OWNER_PASSWORD UI_TYRE_ID UI_SERVICE_ID UI_BASE="http://127.0.0.1:$PORT" UI_OUT="$WORK/ui.json"
node "$UI_DIR/ui-check.cjs" || true
while IFS=$'\t' read -r name pass; do assert_eq "browser: $name" "$pass" "True"; done < <(python3 -c 'import json,sys
for c in json.load(open(sys.argv[1])): print(str(c["check"]).replace("\t"," ")+"\t"+str(c["pass"]))' "$WORK/ui.json")
assert_eq "browser ran every step (14 checks)" "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$WORK/ui.json")" "14"

CUST="$(J customer)"; SITE="$(J site)"; TYRE="$(J tyre)"; TECH="$(J technician)"
SALE="$(SQL "select id from sales where customer_id=$CUST and confirmed_at is not null")"
assert_eq "database: exactly one confirmed sale for the synthetic customer" "$(SQL "select count(*) from sales where customer_id=$CUST and confirmed_at is not null")" "1"
assert_eq "database: the sale is fully paid in cash and not zero" "$(SQL "select (total_ttc_cents>0 and paid_cents=total_ttc_cents and credit_cents=0) from sales where id=${SALE:-0}")" "t"
assert_eq "database: M01 tyre stock 5 -> 4 through a stock movement" "$(SQL "select quantity from stock_levels where product_id=$TYRE and site_id=$SITE")/$(SQL "select count(*) from stock_movements where product_id=$TYRE")" "4/2"
assert_eq "database: the work order of the sale is in progress with the note" "$(SQL "select status||'|'||coalesce(notes,'') from work_orders where sale_id=${SALE:-0}")" "in_progress|TEST note UI"
assert_eq "database: the selected technician is assigned to it" "$(SQL "select count(*) from user_work_order uw join work_orders w on w.id=uw.work_order_id where w.sale_id=${SALE:-0} and uw.user_id=$TECH")" "1"
write_result "$OUT" "pneu-ui-check" "$(python3 -c 'import json,sys; print(json.dumps({"image_revision": sys.argv[1], "browser": "playwright chromium (host)", "screens": ["owner 2FA redirect to profile (D-47)", "admin products table + table search, top-bar global search, customer create form (site manager)", "sale screen /admin/vente", "workshop board /admin/workshop"]}))' "$(docker exec "$WEB" cat /app/REVISION)")"
[ "$FAILED" = 0 ]
