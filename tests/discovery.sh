#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

docker() { return 1; }
SHOP_HOME="$tmp/default"
SHOP=$SHOP_HOME
find_installation
! shop_exists
! cabinet_exists

mkdir -p "$SHOP/cabinet"
printf 'services:\n  remnashop:\n    image: test\n' > "$SHOP/compose.yaml"
printf 'services: {}\n' > "$SHOP/compose.override.yaml"
printf 'services:\n  remnashop-cabinet:\n    image: test\n' > "$SHOP/cabinet/docker-compose.yml"
find_installation
shop_exists
cabinet_exists
test "${SHOP_FILES[0]}" = "$SHOP/compose.yaml"
test "${SHOP_FILES[1]}" = "$SHOP/compose.override.yaml"
test "${CABINET_FILES[0]}" = "$SHOP/cabinet/docker-compose.yml"
show_installation | grep -F 'Кабинет найден'

mkdir -p "$tmp/custom-shop" "$tmp/custom-cabinet"
touch "$tmp/custom-shop/shop.yml" "$tmp/custom-shop/overrides.yml" "$tmp/custom-cabinet/site.yml"
docker() {
    if [[ $1 == inspect ]]; then
        case ${*: -1} in
            remnashop)
                printf 'remnashop\tstore-prod\t%s/custom-shop\t%s/custom-shop/shop.yml,%s/custom-shop/overrides.yml\n' "$tmp" "$tmp" "$tmp" ;;
            remnashop-cabinet)
                printf 'remnashop-cabinet\tcabinet-prod\t%s/custom-cabinet\t%s/custom-cabinet/site.yml\n' "$tmp" "$tmp" ;;
            *) return 1 ;;
        esac
    elif [[ $1 == compose ]]; then
        if [[ ${*: -2} == 'config --services' ]]; then
            printf '%s\n' remnashop remnashop-db remnashop-cabinet remnawave-nginx
        else
            printf '%s\n' "$*"
        fi
    else
        return 1
    fi
}
find_installation
test "$SHOP" = "$tmp/custom-shop"
test "$CABINET_DIR" = "$tmp/custom-cabinet"
test "$(shop ps remnashop)" = "compose --project-directory $tmp/custom-shop --project-name store-prod -f $tmp/custom-shop/shop.yml -f $tmp/custom-shop/overrides.yml ps remnashop"
test "$(cabinet ps remnashop-cabinet)" = "compose --project-directory $tmp/custom-cabinet --project-name cabinet-prod -f $tmp/custom-cabinet/site.yml ps remnashop-cabinet"
test "$(shop_services restart)" = "compose --project-directory $tmp/custom-shop --project-name store-prod -f $tmp/custom-shop/shop.yml -f $tmp/custom-shop/overrides.yml restart remnashop remnashop-db"
before=$(sha256sum "${SHOP_FILES[@]}" "${CABINET_FILES[@]}")
start_services() { return 91; }
setup_proxy() { return 92; }
install_stack
test "$before" = "$(sha256sum "${SHOP_FILES[@]}" "${CABINET_FILES[@]}")"
printf 'Discovery tests passed.\n'
