#!/usr/bin/env bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
bash "$repo/install.sh" --version | grep -Fx '0.0.6'
bash "$repo/install.sh" --preview | grep -F '9. Проверить и обновить установщик'

source "$repo/install.sh"
valid_domain shop.example.com
for bad in 'https://shop.example.com' 'bad/name' 'x;quit.example' '-x.example' 'x..example'; do
    if valid_domain "$bad"; then printf 'accepted invalid domain: %s\n' "$bad" >&2; exit 1; fi
done

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
printf 'APP_CRYPT_KEY=keep\nOTHER=1\n# CABINET_DOMAIN=old\n' > "$tmp/.env"
env_set "$tmp/.env" CABINET_DOMAIN cabinet.example.com
env_set "$tmp/.env" CABINET_DOMAIN new.example.com
grep -Fx 'APP_CRYPT_KEY=keep' "$tmp/.env"
test "$(grep -c '^CABINET_DOMAIN=' "$tmp/.env")" -eq 1
test "$(env_get "$tmp/.env" CABINET_DOMAIN)" = new.example.com

for proxy in caddy nginx; do
    render_proxy "$proxy" shop.example.com web.example.com ops@example.com > "$tmp/$proxy"
    grep -F '/api/v1/auth/bootstrap' "$tmp/$proxy"
    grep -F '/api/v1/telegram' "$tmp/$proxy"
    grep -F '127.0.0.1:5001' "$tmp/$proxy"
    grep -F '127.0.0.1:5000' "$tmp/$proxy"
    grep -F '127.0.0.1:5010' "$tmp/$proxy"
    grep -F 'web.example.com' "$tmp/$proxy"
done

getent() { test "$2" = shop.example.com && printf '192.0.2.1 STREAM\n'; }
check_proxy_input shop.example.com ''
for proxy in caddy nginx; do
    render_proxy "$proxy" shop.example.com '' ops@example.com > "$tmp/$proxy.shop-only"
    grep -F '127.0.0.1:5000' "$tmp/$proxy.shop-only"
    if grep -Eq '127\.0\.0\.1:5010|^server_name[[:space:]]*;' "$tmp/$proxy.shop-only"; then exit 1; fi
done

version_newer 0.1.0 0.0.9
version_newer 0.0.6 0.0.6-rc.1
version_newer 0.0.6 0.0.5
version_newer 0.0.5 0.0.5-rc.1
version_newer 0.0.5 0.0.4
version_newer 0.0.4 0.0.4-rc.1
version_newer 0.0.4 0.0.3
version_newer 0.0.2 0.0.2-rc.3
version_newer 0.0.3 0.0.3-rc.3
if version_newer 0.0.2-rc.3 0.0.2; then exit 1; fi
valid_owner_password 'PreviewOwnerPassword123456'
if valid_owner_password 'SecurePreview123'; then exit 1; fi
if version_newer 0.0.1 0.0.2; then exit 1; fi
if version_newer 0.0.1 0.0.1; then exit 1; fi
printf 'Installer smoke tests passed.\n'
