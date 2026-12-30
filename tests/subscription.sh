#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
DATA=$tmp
PAGE_HOME="$tmp/rw/subscription"
mkdir -p "$tmp/rw"

component_dashboard_state v1.3.1 v1.3.1 v1.3.1 v1.3.1 v1.1.0 v1.1.1
test "$COMPONENT_NOTICE" = yes
for width in 48 79 92; do
    screen=$(dashboard "$width" "$VERSION" prerelease "$SHOP_DISPLAY" "$CABINET_DISPLAY" OK plain '' "$COMPONENT_NOTICE")
    [[ $screen == *'S. Страница подписки'* && $screen == *'U. ! Доступно обновление'* && $screen == *'v1.1.0 → v1.1.1'* ]]
    while IFS= read -r line; do test "${#line}" -le "$width"; done <<< "$screen"
done
component_dashboard_state - - - - v1.1.1 v1.1.1
test -z "$COMPONENT_NOTICE"
test "$PAGE_DISPLAY" = v1.1.1

fixture_digest="sha256:$(printf '%064d' 1)"
other="sha256:$(printf '%064d' 2)"
timeout() { shift; "$@"; }
docker() {
    case "$1 $*" in
        'image '*) echo 'amd64 linux' ;;
        *'.Mounts'*) echo "${mount:-/opt/app/frontend/assets/remnashop.json}" ;;
        *'.Config.Image'*) echo "$PAGE_REPO:${fixture_tag:-latest} $fixture_digest" ;;
        *) return 1 ;;
    esac
}
component_remote() {
    test "$1 $2 $3 $4 $5" = "page ? $fixture_digest amd64 linux" || return 1
    echo 'v1.1.0 v1.1.1'
}
test "$(component_status page)" = 'v1.1.0 v1.1.1'
test "$(page_cached_version "$fixture_digest")" = v1.1.0
if page_cached_version "$other"; then exit 1; fi
component_remote() { return 1; }
test "$(component_status page)" = 'v1.1.0 !'
test "$(fixture_tag=v1.1.1 component_status page)" = 'v1.1.1 !'
test "$(mount=/opt/app/frontend component_status page)" = '~ -'
docker() { return 1; }
test "$(component_status page)" = '- -'
printf 'services:\n  remnawave-subscription-page:\n' > "$tmp/rw/docker-compose.yml"
page_find
test "$PAGE_DIR" = "$tmp/rw"
if page_install v1.1.1 2>/dev/null; then exit 1; fi
test ! -e "$PAGE_HOME"

component_status() {
    if [[ $1 == page ]]; then echo 'v1.1.0 v1.1.1'; else echo '- -'; fi
}
page_update() { echo "$1 $2" > "$tmp/chosen"; }
update_components <<< 3
test "$(cat "$tmp/chosen")" = 'v1.1.0 v1.1.1'
echo 'Subscription page status, discovery, menu and offline checks passed.'
