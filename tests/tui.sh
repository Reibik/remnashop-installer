#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"

test "$(dashboard_notice stable 0.0.1 v0.0.3)" = 'Доступна v0.0.3'
test "$(dashboard_notice prerelease 0.0.2-rc.2 v0.0.2-rc.10)" = 'Доступна v0.0.2-rc.10'
test "$(dashboard_notice prerelease 0.0.2-rc.2 v0.0.2-rc.2)" = 'Версия актуальна'
test "$(dashboard_notice stable 0.0.1 '!')" = 'GitHub недоступен'

wide=$(dashboard 96 0.0.2-rc.2 prerelease v1.1.0 v1.0.1 'Доступна v0.0.2-rc.10')
printf '%s\n' "$wide" | grep -F '9. Проверить и обновить установщик'
printf '%s\n' "$wide" | grep -F 'Доступна v0.0.2-rc.10'
printf '%s\n' "$wide" | grep -E 'Установщик +v0\.0\.2-rc\.2'
printf '%s\n' "$wide" | grep -E 'Remnashop +v1\.1\.0'
printf '%s\n' "$wide" | grep -E 'Кабинет +v1\.0\.1'
short=$(dashboard 48 0.0.2-rc.2 stable v1.1.0 v1.0.1 'Версия актуальна')
while IFS= read -r line; do test "${#line}" -le 48; done <<< "$short"
[[ $short == *'Версия актуальна'* ]]
[[ $wide != *$'\e'* ]]
for action in {1..9}; do
    title=${MENU_ITEMS[action]}
    panel=$(dashboard 96 0.0.2-rc.3 prerelease v1.1.0 v1.0.1 'Доступна v0.0.2-rc.10' plain "$title")
    [[ $panel == *'ОПЕРАЦИЯ'* && $panel == *"$title"* && $panel == *'ВЕРСИИ'* && $panel == *'Доступна v0.0.2-rc.10'* ]]
    [[ $panel != *'УПРАВЛЕНИЕ'* ]]
done
panel=$(dashboard 45 0.0.2-rc.3 stable v1.1.0 v1.0.1 'Версия актуальна' plain "${MENU_ITEMS[4]}")
[[ $panel == *'ОПЕРАЦИЯ'* && $panel == *'Версия актуальна'* ]]
while IFS= read -r line; do test "${#line}" -le 45; done <<< "$panel"

docker() { printf '%s\n' 'ghcr.io/remnashop/remnashop:v1.1.0'; }
test "$(dashboard_image_version remnashop)" = v1.1.0
docker() { return 1; }
test "$(dashboard_image_version remnashop)" = ''
printf 'Terminal dashboard tests passed.\n'
