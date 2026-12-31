#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"

test "$(dashboard_notice stable 0.0.1 v0.0.3)" = 'Доступна v0.0.3'
test "$(dashboard_notice prerelease 0.0.2-rc.2 v0.0.2-rc.10)" = 'Доступна v0.0.2-rc.10'
test "$(dashboard_notice prerelease 0.0.2-rc.2 v0.0.2-rc.2)" = 'Версия актуальна'
test "$(dashboard_notice stable 0.0.1 '!')" = 'GitHub недоступен'

[[ $(VERSION=0.0.5 menu_text) == *'Демо · Release'* ]]
[[ $(VERSION=0.0.5-rc.1 menu_text) == *'Демо · Pre-release'* ]]

wide=$(dashboard 96 0.0.2-rc.2 prerelease v1.1.0 v1.0.1 'Доступна v0.0.2-rc.10')
printf '%s\n' "$wide" | grep -F '9. Проверить и обновить установщик'
printf '%s\n' "$wide" | grep -F 'Доступна v0.0.2-rc.10'
printf '%s\n' "$wide" | grep -E 'Установщик +v0\.0\.2-rc\.2'
printf '%s\n' "$wide" | grep -E 'Remnashop +v1\.1\.0'
printf '%s\n' "$wide" | grep -E 'Кабинет +v1\.0\.1'
short=$(dashboard 48 0.0.2-rc.2 stable v1.1.0 v1.0.1 'Версия актуальна')
while IFS= read -r line; do test "${#line}" -le 48; done <<< "$short"
[[ $short == *'Установщик актуален'* ]]
[[ $wide != *$'\e'* ]]
for action in {1..11}; do
    title=${MENU_ITEMS[action]}
    panel=$(dashboard 96 0.0.2-rc.3 prerelease v1.1.0 v1.0.1 'Доступна v0.0.2-rc.10' plain "$title")
    [[ $panel == *'ОПЕРАЦИЯ'* && $panel == *"$title"* && $panel == *'ВЕРСИИ'* && $panel == *'Доступна v0.0.2-rc.10'* ]]
    [[ $panel != *'УПРАВЛЕНИЕ'* ]]
done
panel=$(dashboard 45 0.0.2-rc.3 stable v1.1.0 v1.0.1 'Версия актуальна' plain "${MENU_ITEMS[4]}")
[[ $panel == *'ОПЕРАЦИЯ'* && $panel == *'Установщик актуален'* ]]
while IFS= read -r line; do test "${#line}" -le 45; done <<< "$panel"


# Plain and coloured frames span the requested number of cells, including
# compact terminals and both sides of the layout breakpoint.
PAGE_DISPLAY='v1.1.0 → v1.1.1'
for width in 28 40 48 74 75 79 96 112; do
    for height in 12 17 21 24; do
        frame=$(dashboard "$width" "$VERSION" prerelease v1.3.1 v1.3.1 'Версия актуальна' plain '' yes 10 "$height")
        [[ $frame == *'› U.'* && $frame == *'0 Выход'* || $frame == *'› U.'* && $frame == *'0  Выход'* ]]
        test "$(wc -l <<< "$frame")" -le "$height"
        while IFS= read -r line; do test "${#line}" -eq "$width"; done <<< "$frame"
    done
done
full=$(dashboard 96 "$VERSION" prerelease v1.3.1 v1.3.1 'Версия актуальна' plain '' yes 11)
[[ $full == *'Установщик актуален'* && $full == *'U · Есть обновления'* && $full == *'› S.'* && $full == *'Установите, обновите или'* ]]
test "$(NO_COLOR=1 dashboard 96 "$VERSION" prerelease v1.3.1 v1.3.1 'Версия актуальна' color '' yes 11)" = "$full"
for term in xterm xterm-256color; do
    coloured=$(NO_COLOR='' COLORTERM='' TERM=$term dashboard 96 "$VERSION" prerelease v1.3.1 v1.3.1 'Версия актуальна' color '' yes 11)
    [[ $coloured == *$'\e['* ]]
    test "$(sed -E $'s/\e\\[[0-9;]*m//g' <<< "$coloured")" = "$full"
done
cursor=0
tui_arrow <<< '[A'
test "${MENU_ORDER[cursor]}" = 10
tui_arrow <<< 'OB'
test "${MENU_ORDER[cursor]}" = 1
tui_arrow <<< '[3~'
test "$cursor" = 0

# Static previews use the same renderer as live actions and never call Docker.
(
    docker() { exit 91; }
    export NO_COLOR=1
    logs=$(tui_preview_action logs)
    [[ $logs == *'ЖУРНАЛ'* && $logs == *'12:41:13'* && $logs == *'GET /api/auth/methods'* ]]
    [[ $logs == *'Проблем 2'* && $logs != *'192.0.2.1'* && $logs != *$'\e'* ]]
    [[ $(tui_preview_action check) == *'Telegram webhook: OK'* ]]
    UI_PREVIEW=yes
    for cols in 30 47 76 81 113 180; do
        frame=$(tui_sample logs | tui_console 6 24 "$cols" "${MENU_ITEMS[6]}" "$VERSION" prerelease v1 v2 'Версия актуальна')
        width=$((cols-1))
        if ((width > 112)); then width=112; fi
        while IFS= read -r line; do test "${#line}" -eq "$width"; done <<< "$frame"
        test "$(wc -l <<< "$frame")" -le 24
    done
)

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
