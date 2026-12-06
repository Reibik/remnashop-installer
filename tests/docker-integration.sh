#!/usr/bin/env bash
set -Eeuo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$root/install.sh"
for name in ri-v001-caddy ri-v001-nginx ri-v001-panel remnashop remnashop-db remnashop-redis remnashop-telegram remnashop-worker remnashop-scheduler remnashop-admin-api remnashop-cabinet; do
    if docker container inspect "$name" >/dev/null 2>&1; then die "Already exists: $name"; fi
done
for name in remnashop-db-data remnashop-redis-data remnashop-media-data; do
    if docker volume inspect "$name" >/dev/null 2>&1; then die "Already exists: $name"; fi
done
if docker network inspect "$NETWORK" >/dev/null 2>&1; then die "Already exists: $NETWORK"; fi
tmp=$(mktemp -d)
SHOP="$tmp/shop"
DATA="$tmp/installer"
cleanup() {
    docker rm -f ri-v001-caddy ri-v001-nginx ri-v001-panel >/dev/null 2>&1 || true
    if cabinet_exists; then cabinet down --volumes >/dev/null 2>&1 || true; fi
    if [[ -f $SHOP/docker-compose.yml ]]; then shop down --volumes >/dev/null 2>&1 || true; fi
    docker network rm "$NETWORK" >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir -p "$SHOP/logs" "$SHOP/backups" "$DATA"
install -m 600 "$root/templates/shop.yml" "$SHOP/docker-compose.yml"
env_set "$SHOP/.env" APP_DOMAIN shop.example.com
env_set "$SHOP/.env" APP_CRYPT_KEY "$(openssl rand -base64 32)"
env_set "$SHOP/.env" APP_JWT_SECRET "$(openssl rand -hex 48)"
env_set "$SHOP/.env" DATABASE_PASSWORD "$(openssl rand -hex 32)"
env_set "$SHOP/.env" REDIS_PASSWORD "$(openssl rand -hex 32)"
PANEL_HOST=remnawave
PANEL_COOKIE=''
PANEL_TOKEN=only-for-local-tests
PANEL_SECRET=$(openssl rand -hex 32)
write_panel "$SHOP/.env"
create_cabinet_files web.example.com "$(openssl rand -hex 32)"
docker network create "$NETWORK"
fixture=$(cat <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer

class Panel(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer only-for-local-tests":
            self.send_error(401)
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"response":{}}')

HTTPServer(("0.0.0.0", 3000), Panel).serve_forever()
PY
)
docker run -d --name ri-v001-panel --network "$NETWORK" --network-alias remnawave python:3.12-alpine \
    python -c "$fixture"
for _ in {1..5}; do
    if probe_panel; then break; fi
    sleep 2
done
probe_panel
if (PANEL_TOKEN=invalid-token; probe_panel); then
    say 'The test panel accepted the wrong token.'; exit 1
fi
start_services
before=$(sha256sum "$SHOP/.env" "$SHOP/cabinet/.env")
test_shop=$SHOP
SHOP_HOME="$tmp/empty-default"
find_installation
test "$SHOP" = "$test_shop"
test "$CABINET_DIR" = "$SHOP/cabinet"
test "$SHOP_PROJECT" = shop
test "$CABINET_PROJECT" = cabinet
install_stack
test "$before" = "$(sha256sum "$SHOP/.env" "$SHOP/cabinet/.env")"
start_services
test "$before" = "$(sha256sum "$SHOP/.env" "$SHOP/cabinet/.env")"
wait_http http://127.0.0.1:5001/health
printf 'preview-owner\nPreviewOwnerPassword123456\nPreviewOwnerPassword123456\n' | setup_owner
curl -fsS http://127.0.0.1:5000/api/v1/auth/status |
    python3 -c 'import json,sys; v=json.load(sys.stdin); assert v["is_login_allowed"] and not v["is_register_allowed"]'
curl -fsS http://127.0.0.1:5010/api/auth/methods |
    python3 -c 'import json,sys; assert "telegram_webapp" in json.load(sys.stdin)'
backup_stack
dump=$(find "$DATA/backups" -name database.dump -size +100c -print -quit)
test -s "$dump"
tar -tzf "$(dirname -- "$dump")/config.tar.gz" | grep -Fx './shop/paths.tsv'
tar -tzf "$(dirname -- "$dump")/config.tar.gz" | grep -Fx './cabinet/paths.tsv'
shop exec -T remnashop-db sh -c 'createdb -U "$POSTGRES_USER" restore_check'
shop exec -T remnashop-db sh -c 'pg_restore --exit-on-error --no-owner -U "$POSTGRES_USER" -d restore_check' < "$dump"
shop exec -T remnashop-db sh -c 'psql -v ON_ERROR_STOP=1 -At -U "$POSTGRES_USER" -d restore_check -c "select count(*) from users"' | grep -Fx 1

# Use the mutable tags shipped in the official Compose files.
shop_base="$SHOP/docker-compose.yml"
docker image tag ghcr.io/remnashop/remnashop:v1.1.0 ghcr.io/remnashop/remnashop:latest
sed -i 's|remnashop:v1.1.0$|remnashop:latest|' "$shop_base"
shop up -d --no-deps --pull never --wait --wait-timeout 120 remnashop
read -r shop_version _ < <(component_local shop)
test "$shop_version" = v1.1.0

cabinet_base="$SHOP/cabinet/docker-compose.yml"
docker image tag ghcr.io/remnashop/remnashop-cabinet:v1.1.0 ghcr.io/remnashop/remnashop-cabinet:latest
sed -i 's|remnashop-cabinet:v1.1.0|remnashop-cabinet:latest|' "$cabinet_base"
cabinet up -d --no-deps --pull never remnashop-cabinet
read -r cabinet_version _ < <(component_local cabinet)
test "$cabinet_version" = v1.1.0
shop_id=$(shop ps -q remnashop)
database_id=$(shop ps -q remnashop-db)
before=$(sha256sum "$SHOP/.env" "$SHOP/docker-compose.yml" "$SHOP/cabinet/.env" "$cabinet_base")
component_remote() { if [[ $1 == shop ]]; then printf '%s v1.1.0\n' "$2"; else printf '%s v1.1.1\n' "$2"; fi; }
update_components < <(printf '2\ny\n')
test "$(docker inspect --type container --format '{{.Config.Image}}' remnashop-cabinet)" = ghcr.io/remnashop/remnashop-cabinet:v1.1.1
test "$(component_build_version cabinet)" = v1.1.1
test "$shop_id" = "$(shop ps -q remnashop)"
test "$database_id" = "$(shop ps -q remnashop-db)"
test "$before" = "$(sha256sum "$SHOP/.env" "$SHOP/docker-compose.yml" "$SHOP/cabinet/.env" "$cabinet_base")"
find_installation
cabinet config --images | grep -Fx 'ghcr.io/remnashop/remnashop-cabinet:v1.1.1'
curl --retry 5 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:5010/api/auth/methods |
    python3 -c 'import json,sys; assert "telegram_webapp" in json.load(sys.stdin)'

routes() {
    local code
    local -a shop_https=(curl -kfsS --noproxy '*' --resolve shop.example.com:443:127.0.0.1)
    local -a web_https=(curl -kfsS --noproxy '*' --resolve web.example.com:443:127.0.0.1)
    for _ in {1..15}; do
        if "${shop_https[@]}" -o /dev/null https://shop.example.com/api/v1/auth/status; then break; fi
        sleep 1
    done
    "${shop_https[@]}" -o /dev/null https://shop.example.com/api/v1/auth/status
    "${web_https[@]}" -o /dev/null https://web.example.com/api/auth/methods
    local direct proxied
    direct=$(curl -sS -X POST -H 'Content-Type: application/json' --data '{}' http://127.0.0.1:5001/api/v1/telegram)
    proxied=$(curl -ksS --noproxy '*' --resolve shop.example.com:443:127.0.0.1 -X POST -H 'Content-Type: application/json' --data '{}' https://shop.example.com/api/v1/telegram)
    test -n "$direct"
    test "$direct" = "$proxied"
    code=$(curl -ksS --noproxy '*' --resolve shop.example.com:443:127.0.0.1 -o /dev/null -w '%{http_code}' \
        -X POST -H 'Content-Type: application/json' --data '{}' https://shop.example.com/api/v1/auth/bootstrap)
    test "$code" = 403
}
render_proxy caddy shop.example.com web.example.com |
    sed 's/^ *$/    tls internal/' > "$tmp/Caddyfile"
docker run -d --name ri-v001-caddy --network host -v "$tmp/Caddyfile:/etc/caddy/Caddyfile:ro" caddy:2-alpine
routes
docker rm -f ri-v001-caddy
mkdir -p "$tmp/cert/shop.example.com"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=shop.example.com \
    -keyout "$tmp/cert/shop.example.com/privkey.pem" -out "$tmp/cert/shop.example.com/fullchain.pem"
render_proxy nginx shop.example.com web.example.com > "$tmp/nginx.conf"
docker run -d --name ri-v001-nginx --network host -v "$tmp/nginx.conf:/etc/nginx/conf.d/default.conf:ro" \
    -v "$tmp/cert:/etc/letsencrypt/live:ro" nginx:stable-alpine
routes
say 'Docker integration checks passed.'
