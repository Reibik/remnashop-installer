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
for action in {1..10}; do
    title=${MENU_ITEMS[action]}
    panel=$(dashboard 96 0.0.2-rc.3 prerelease v1.1.0 v1.0.1 'Доступна v0.0.2-rc.10' plain "$title")
    [[ $panel == *'ОПЕРАЦИЯ'* && $panel == *"$title"* && $panel == *'ВЕРСИИ'* && $panel == *'Доступна v0.0.2-rc.10'* ]]
    [[ $panel != *'УПРАВЛЕНИЕ'* ]]
done
panel=$(dashboard 45 0.0.2-rc.3 stable v1.1.0 v1.0.1 'Версия актуальна' plain "${MENU_ITEMS[4]}")
[[ $panel == *'ОПЕРАЦИЯ'* && $panel == *'Версия актуальна'* ]]
while IFS= read -r line; do test "${#line}" -le 45; done <<< "$panel"

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
output=$(
    DATA=$tmp
    updated_entry="$DATA/releases/9.9.9/install.sh"
    mkdir -p -- "$(dirname -- "$updated_entry")"
    printf '#!/usr/bin/env bash\nprintf "NEW INSTALLER\\n"\n' > "$updated_entry"
    chmod +x "$updated_entry"
    tui_supported() { return 1; }
    read_channel() { say stable; }
    readlink() { if [[ -f $DATA/switched ]]; then say "$updated_entry"; else say "$ENTRY"; fi; }
    active_version() { say "$VERSION"; }
    component_status() { say '- -'; }
    find_installation() { :; }
    show_installation() { :; }
    bash() {
        if [[ $3 == 9 ]]; then touch "$DATA/switched"; else say 'OLD ACTION'; fi
    }
    entrypoint < <(printf '9\n\n5\n\n0\n')
)
[[ $output == *'NEW INSTALLER'* && $output != *'OLD ACTION'* ]]

printf 'Terminal dashboard tests passed.\n'
