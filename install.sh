#!/usr/bin/env bash
set -Eeuo pipefail

VERSION=0.0.6-rc.1
GITHUB_REPO=Reibik/remnashop-installer
SHOP_HOME=/opt/remnashop
SHOP=$SHOP_HOME
DATA=/opt/remnashop-installer
ENTRY=$(realpath -- "${BASH_SOURCE[0]}")
ROOT=$(dirname -- "$ENTRY")
NETWORK=remnawave-network
umask 077

# shellcheck source=lib/stack.sh
source "$ROOT/lib/stack.sh"
# shellcheck source=lib/proxy.sh
source "$ROOT/lib/proxy.sh"
# shellcheck source=lib/release.sh
source "$ROOT/lib/release.sh"

say() { printf '%s\n' "$*"; }
die() { say "$*" >&2; exit 1; }
need_root() { [[ $EUID -eq 0 ]] || die 'Запустите действие через sudo.'; }
need_shop() {
    shop_exists || die 'Установка Remnashop не обнаружена.'
    [[ -f $SHOP/.env ]] || die "Файл $SHOP/.env не найден. Проверьте конфигурацию проекта."
}
need_docker() { docker info >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 || die 'Docker Engine или Compose недоступен.'; }
valid_domain() {
    local label
    [[ $1 =~ ^[a-zA-Z0-9.-]{1,253}$ && $1 == *.* && $1 != .* && $1 != *. && $1 != *..* ]] || return 1
    local -a labels
    IFS=. read -r -a labels <<< "$1"
    for label in "${labels[@]}"; do
        [[ $label =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || return 1
    done
    [[ ${labels[-1]} =~ [a-zA-Z] ]]
}
# A complete prompt line lets the renderer flush before read waits for input.
# read -s remains in charge of disabling echo for credentials.
tui_read() {
    local -a flags=(-r)
    if [[ $1 == -s ]]; then flags+=(-s); shift; fi
    if [[ ${RS_CONSOLE:-} == 1 ]]; then
        read "${flags[@]}" -p $'\036'"$1"$'\n' "$2"
    else
        read "${flags[@]}" -p "$1" "$2"
    fi
}
read_domain() {
    local value
    tui_read "$1: " value
    valid_domain "$value" || die 'Введите домен без https://, пути и порта.'
    printf '%s\n' "${value,,}"
}
confirm() {
    local answer
    tui_read "$1 [y/N]: " answer
    [[ $answer == [yY] ]]
}
env_get() {
    local line
    line=$(awk -v key="$2" 'index($0,key "=")==1 {print substr($0,length(key)+2); exit}' "$1")
    if [[ $line =~ ^\'(.*)\'$ || $line =~ ^\"(.*)\"$ ]]; then line=${BASH_REMATCH[1]}; fi
    printf '%s\n' "$line"
}
env_set() {
    local file=$1 key=$2 value=$3 tmp
    [[ $key =~ ^[A-Z_][A-Z0-9_]*$ && $value =~ ^[a-zA-Z0-9._~+%=/:-]*$ ]] || die "Недопустимое значение $key."
    tmp=$(mktemp "${file}.XXXXXX") || return
    if [[ -f $file ]]; then awk -v key="$key" 'index($0,key "=")!=1' "$file" > "$tmp" || return; fi
    printf '%s=%s\n' "$key" "$value" >> "$tmp" || return
    mv -f -- "$tmp" "$file"
}
host_checks() {
    local os=unknown version=unknown arch disk mem
    if [[ -r /etc/os-release ]]; then
        os=$(awk -F= '$1=="ID"{gsub(/"/,"",$2);print $2}' /etc/os-release)
        version=$(awk -F= '$1=="VERSION_ID"{gsub(/"/,"",$2);print $2}' /etc/os-release)
    fi
    arch=$(uname -m)
    say "ОС: $os $version ($arch)"
    [[ $os == ubuntu && $version == 24.04 && ( $arch == x86_64 || $arch == aarch64 ) ]] || return 1
    disk=$(df -Pm /opt | awk 'END{print $4}')
    mem=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)
    say "Свободно в /opt: $disk МиБ. ОЗУ: $mem МиБ."
    ((disk >= 2048 && mem >= 1800)) || return 1
    if ((mem < 3800)); then say 'Для магазина и панели на одном VPS рекомендуется от 4 ГБ RAM.'; fi
    if command -v ss >/dev/null; then
        say 'Слушатели на 80/443:'
        ss -ltnp '( sport = :80 or sport = :443 )'
    fi
}
deps() {
    local pkg
    local -a missing=()
    for pkg in ca-certificates curl openssl iproute2 python3 tar coreutils util-linux; do
        if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -Fx 'install ok installed' >/dev/null; then missing+=("$pkg"); fi
    done
    if ! command -v docker >/dev/null; then
        missing+=(docker.io docker-compose-v2)
    elif ! docker compose version >/dev/null 2>&1; then
        if dpkg-query -W -f='${Status}' docker-ce 2>/dev/null | grep -Fx 'install ok installed' >/dev/null; then
            missing+=(docker-compose-plugin)
        else
            missing+=(docker-compose-v2)
        fi
    fi
    if ((${#missing[@]})); then
        apt-get update
        apt-get install -y -- "${missing[@]}"
    fi
    need_docker
}
MENU_ITEMS=(
    '0. Выход'
    '1. Установить магазин и кабинет'
    '2. Добавить веб-кабинет'
    '3. Подключить Remnawave'
    '4. Настроить прокси и HTTPS'
    '5. Проверить сервисы и вебхуки'
    '6. Посмотреть логи'
    '7. Перезапустить Remnashop'
    '8. Сделать резервную копию'
    '9. Проверить и обновить установщик'
    'U. Обновить компоненты'
    'S. Страница подписки'
)

dashboard_notice() {
    local channel=$1 installed=$2 tag=$3
    if [[ -z $channel ]]; then say 'Канал не выбран'
    elif [[ -z $tag ]]; then say 'Проверяем GitHub…'
    elif [[ $tag == '!' ]]; then say 'GitHub недоступен'
    elif version_newer "${tag#v}" "$installed"; then say "Доступна $tag"
    else say 'Версия актуальна'
    fi
}
component_version_text() {
    local installed=$1 latest=$2
    case $installed in
        -) say '—'; return ;;
        '~') say 'Другой образ'; return ;;
    esac
    if [[ $installed == '?' && $latest == '!' ]]; then
        say 'Неизвестна · сбой проверки'
    elif [[ $latest == '!' ]]; then
        say "$installed · сбой проверки"
    elif [[ $installed == '?' ]]; then
        if component_tag "$latest"; then say "Неизвестна (релиз $latest)"; else say 'Неизвестна'; fi
    elif component_newer "$installed" "$latest"; then
        say "$installed → $latest"
    else
        say "$installed"
    fi
}
local_version_text() {
    local installed
    read -r installed _ < <(component_local "$1")
    component_version_text "$installed" '-'
}
# Item numbers remain the public --action interface; visual order is independent.
MENU_ORDER=(1 2 3 4 11 5 6 7 8 9 10)
MENU_HINTS=(
    ''
    'Установка магазина|и веб-кабинета с нуля.'
    'Подключите веб-кабинет|к работающему магазину.'
    'Проверьте адрес панели|и доступ к API Remnawave.'
    'Выберите Caddy, Nginx|или свой обратный прокси.'
    'Проверьте HTTPS, сервисы|и вебхуки Telegram.'
    'Посмотрите последние|сообщения контейнеров.'
    'При перезапуске магазин|будет недоступен.'
    'Сохраните базу данных,|файлы и настройки.'
    'Смените канал или версию|самого установщика.'
    'Выберите компонент.|Перед обновлением будет|создана резервная копия.'
    'Установите, обновите или|перезапустите страницу|подписки.'
)

# All layout widths refer to visible cells; escape sequences are added last.
dashboard_cell() {
    local size=$1 text=$2
    ((size > 0)) || return 0
    if ((${#text} > size)); then text="${text:0:size-1}…"; fi
    printf '%s%*s' "$text" "$((size - ${#text}))" ''
}
dashboard_pair() {
    local size=$1 label=$2 value=$3 style=$4 space
    space=$((size - ${#value} - 2))
    ((space > ${#label})) || space=$((${#label} + 1))
    printf '%s' "$muted"
    dashboard_cell "$space" "$label"
    printf '%s' "$style"
    dashboard_cell "$((size - space))" "$value"
}
dashboard_item() {
    local size=$1 index=$2 label=${MENU_ITEMS[$2]} style=$ink marker=' ' hot=$mint
    if [[ $index == 10 && $component_updates == yes ]]; then
        label='U. Доступно обновление'
        style=$gold
        hot=$gold
    elif [[ $index == 9 && $notice == Доступна* ]]; then
        style=$gold
        hot=$gold
    fi
    if ((size < ${#label} + 3)); then label=${compact_titles[index]}; fi
    if [[ $index == "$selected" ]]; then
        marker='›'
        style=$highlight
        hot=$highlight
    fi
    printf '%s %s %s%s' "$hot" "$marker" "${label:0:2}" "$style"
    dashboard_cell "$((size - 5))" "${label:2}"
}
dashboard_palette() {
    if [[ $1 == color && -z ${NO_COLOR:-} ]]; then
        reset=$'\e[0m'
        if [[ ${COLORTERM:-} == truecolor || ${COLORTERM:-} == 24bit ]]; then
            bar=$'\e[0;48;2;14;25;40m'
            border=$bar$'\e[38;2;56;91;107m'
            ink=$bar$'\e[38;2;225;235;244m'
            muted=$bar$'\e[38;2;154;180;201m'
            mint=$bar$'\e[1;38;2;87;225;190m'
            red=$bar$'\e[1;38;2;255;135;142m'
            gold=$bar$'\e[1;38;2;255;204;105m'
            heading=$bar$'\e[1;38;2;142;188;255m'
            highlight=$'\e[0;1;38;2;8;38;43;48;2;100;230;196m'
        elif [[ ${TERM:-} == *256color* ]]; then
            bar=$'\e[0;48;5;234m'
            border=$bar$'\e[38;5;66m'
            ink=$bar$'\e[38;5;255m'
            muted=$bar$'\e[38;5;152m'
            mint=$bar$'\e[1;38;5;85m'
            red=$bar$'\e[1;38;5;210m'
            gold=$bar$'\e[1;38;5;222m'
            heading=$bar$'\e[1;38;5;111m'
            highlight=$'\e[0;1;38;5;234;48;5;85m'
        else
            border=$'\e[0;36m'; ink=$reset; muted=$reset; mint=$'\e[1;36m'
            red=$'\e[1;31m'; gold=$'\e[1;33m'; heading=$'\e[1;34m'; highlight=$'\e[0;1;7m'
        fi
    fi
}
dashboard() {
    local width=$1 version=$2 channel=$3 shop_version=$4 cabinet_version=$5 notice=$6
    local page=${8:-} component_updates=${9:-} selected=${10:-0} height=${11:-24}
    local border='' ink='' muted='' mint='' gold='' highlight='' reset='' heading='' bar='' red=''
    local inner left right rule i n key item title badge footer installer_state update_state
    local -a compact_titles=('0. Выход' '1. Магазин и кабинет' '2. Добавить кабинет' '3. Панель Remnawave'
        '4. Прокси и HTTPS' '5. Проверка сервисов' '6. Логи' '7. Перезапуск' '8. Резервная копия'
        '9. Установщик' 'U. Обновления' 'S. Страница подписки')
    local -a labels=('Remnashop' 'Кабинет' 'Подписка' 'Установщик')
    local -a values=("$shop_version" "$cabinet_version" "${PAGE_DISPLAY:-—}" "v$version")
    local -a hints=() menu=() side=() styles=()
    ((width >= 28)) || width=28
    ((width <= 112)) || width=112
    inner=$((width - 2))
    left=$((inner / 2))
    ((left >= 40)) || left=40
    right=$((inner - left - 1))
    dashboard_palette "${7:-}"
    case $channel in stable) badge=Release ;; prerelease) badge=Pre-release ;; *) badge='Выбор канала' ;; esac
    title='  >_  REMNASHOP  /  Installer'
    if [[ ${UI_PREVIEW:-} == yes ]]; then badge="Демо · $badge"; fi
    if ((inner < ${#title} + ${#badge} + 5)); then title='  REMNASHOP'; fi
    if ((inner < ${#title} + ${#badge} + 3)); then title=' RS'; fi
    printf -v rule '%*s' "$inner" ''
    rule=${rule// /─}
    printf '%s╭%s╮%s\n' "$border" "$rule" "$reset"
    printf '%s│%s' "$border" "$mint"
    dashboard_cell "$((inner - ${#badge} - 2))" "$title"
    printf '%s%s  %s│%s\n' "$heading" "$badge" "$border" "$reset"
    installer_state=$notice
    if [[ $notice == 'Версия актуальна' ]]; then installer_state='Установщик актуален'; fi
    if [[ $notice == Доступна* ]]; then installer_state="9 · $notice"; fi
    update_state='Компоненты без обновлений'
    if [[ $component_updates == yes || " ${values[*]} " == *' → '* ]]; then
        update_state='U · Есть обновления'
    elif [[ " ${values[*]} " == *' … '* ]]; then
        update_state='Проверяем компоненты…'
    elif [[ " ${values[*]} " == *'сбой'* || " ${values[*]} " == *'Неизвестна'* || " ${values[*]} " == *'Другой образ'* ]]; then
        update_state='Проверены не все версии'
    elif [[ $shop_version == — && $cabinet_version == — && ${PAGE_DISPLAY:-—} == — ]]; then
        update_state='Нет данных о версиях'
    elif [[ $notice == 'Управление каналом' || $notice == 'Канал не выбран' ]]; then
        update_state='Локальные версии'
    fi
    for i in 0 1 2 3; do
        styles[i]=$ink
        case ${values[i]} in
            *' → '*|*сбой*|Неизвестна*) styles[i]=$gold ;;
            —|…|'Другой образ') styles[i]=$muted ;;
        esac
    done
    if [[ -n $page ]]; then
        menu=('ОПЕРАЦИЯ' "$page")
        for i in "${MENU_ORDER[@]}"; do
            if [[ $page == "${MENU_ITEMS[i]}" ]]; then selected=$i; break; fi
        done
    elif ((right >= 32 && height >= 22)); then
        menu=('УСТАНОВКА И НАСТРОЙКА' 1 2 3 4 11 '' 'ОБСЛУЖИВАНИЕ' 5 6 7 8 '' 'ОБНОВЛЕНИЯ' 9 10)
    else
        menu=("${MENU_ORDER[@]}")
    fi
    IFS='|' read -ra hints <<< "${MENU_HINTS[selected]}"
    if [[ -z $page ]] && ((height < 17 || (right < 32 && height < 22))); then
        # Short terminals scroll the selection rather than the whole frame.
        local start=0 visible=$((height - 6))
        ((visible > 0)) || visible=1
        for i in "${!menu[@]}"; do
            if [[ ${menu[i]} == "$selected" ]] && ((i >= visible)); then start=$((i - visible + 1)); fi
        done
        printf '%s├%s┤%s\n' "$border" "$rule" "$reset"
        for key in "${menu[@]:start:visible}"; do
            printf '%s│' "$border"
            dashboard_item "$inner" "$key"
            printf '%s│%s\n' "$border" "$reset"
        done
        printf '%s├%s┤%s\n' "$border" "$rule" "$reset"
    elif ((right >= 32)); then
        printf '%s├%s┬%s┤%s\n' "$border" "${rule:0:left}" "${rule:0:right}" "$reset"
        side=('ВЕРСИИ' 0 1 2 3 '' "$installer_state" "$update_state")
        if [[ -n $page ]]; then
            if ((${#page} + 3 > left && selected > 0)); then menu[1]=${compact_titles[selected]}; fi
            menu+=('' "${hints[@]}")
        elif ((height >= 22)); then
            side=('ВЕРСИИ' 0 1 2 3 '' '' 'СТАТУС' "$installer_state" "$update_state" '' '' 'ПОДСКАЗКА' "${hints[@]}")
        fi
        n=${#menu[@]}
        ((n >= ${#side[@]})) || n=${#side[@]}
        for ((i=0;i<n;i++)); do
            printf '%s│' "$border"
            item=${menu[i]:-}
            if [[ -z $page && $item =~ ^[0-9]+$ ]]; then
                dashboard_item "$left" "$item"
            else
                if [[ -z $page || $i == 0 ]]; then printf '%s' "$heading"
                elif ((i == 1)); then printf '%s' "$mint"
                else printf '%s' "$muted"; fi
                dashboard_cell "$left" "  $item"
            fi
            printf '%s│' "$border"
            key=${side[i]:-}
            if [[ $key =~ ^[0-3]$ ]]; then
                dashboard_pair "$right" "  ${labels[key]}" "${values[key]}" "${styles[key]}"
            else
                case $key in
                    ВЕРСИИ|СТАТУС|ПОДСКАЗКА) printf '%s' "$heading" ;;
                    '9 · '*|'U · '*|'GitHub недоступен'|'Проверены не все версии') printf '%s' "$gold" ;;
                    'Установщик актуален') printf '%s' "$mint" ;;
                    *) printf '%s' "$muted" ;;
                esac
                dashboard_cell "$right" "  $key"
            fi
            printf '%s│%s\n' "$border" "$reset"
        done
        if [[ -n $page ]]; then
            printf '%s╰%s┴%s╯%s\n' "$border" "${rule:0:left}" "${rule:0:right}" "$reset"
            return
        fi
        printf '%s├%s┴%s┤%s\n' "$border" "${rule:0:left}" "${rule:0:right}" "$reset"
    else
        printf '%s├%s┤%s\n' "$border" "$rule" "$reset"
        if [[ -n $page ]]; then
            if ((${#page} + 2 > inner && selected > 0)); then page=${compact_titles[selected]}; fi
            printf '%s│%s' "$border" "$heading"; dashboard_cell "$inner" ' ОПЕРАЦИЯ'; printf '%s│%s\n' "$border" "$reset"
            printf '%s│%s' "$border" "$mint"; dashboard_cell "$inner" " $page"; printf '%s│%s\n' "$border" "$reset"
        else
            for key in "${menu[@]}"; do
                printf '%s│' "$border"
                dashboard_item "$inner" "$key"
                printf '%s│%s\n' "$border" "$reset"
            done
        fi
        printf '%s├─%s ВЕРСИИ %s%s┤%s\n' "$border" "$heading" "$border" "${rule:9}" "$reset"
        for i in 0 1 2 3; do
            printf '%s│' "$border"
            dashboard_pair "$inner" " ${labels[i]}" "${values[i]}" "${styles[i]}"
            printf '%s│%s\n' "$border" "$reset"
        done
        printf '%s│%s' "$border" "$muted"; dashboard_cell "$inner" " $installer_state"; printf '%s│%s\n' "$border" "$reset"
    fi
    if [[ -z $page ]]; then
        footer='  ↑ ↓  Выбор    ·    Enter  Открыть    ·    1–9, S, U  Быстрый запуск    ·    0  Выход'
        if ((inner < ${#footer})); then footer='  ↑ ↓  Выбор    ·    Enter  Открыть    ·    1–9  S  U    ·    0  Выход'; fi
        if ((inner < ${#footer})); then footer=' ↑↓ Выбор   Enter Открыть   1–9 S U   0 Выход'; fi
        if ((inner < ${#footer})); then footer=' ↑↓  Enter   1–9 S U   0 Выход'; fi
        if ((inner < ${#footer})); then footer=' ↑↓ Enter  1–9 SU  0 Выход'; fi
        if [[ ${UI_PLAIN_INPUT:-} == yes ]]; then footer=' 1–9, S, U · 0 Выход'; fi
        printf '%s│%s' "$border" "$muted"; dashboard_cell "$inner" "$footer"; printf '%s│%s\n' "$border" "$reset"
    fi
    printf '%s╰%s╯%s\n' "$border" "$rule" "$reset"
}
menu_text() {
    local mode=plain channel=stable cols=97 rows=24 UI_PREVIEW=yes PAGE_DISPLAY='v1.1.0 → v1.1.1'
    if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then
        mode=color
        read -r rows cols <<< "$(tui_dimensions)"
    fi
    if [[ $VERSION == *-* ]]; then channel=prerelease; fi
    dashboard "$((cols - 1))" "$VERSION" "$channel" v1.3.1 v1.3.1 'Версия актуальна' "$mode" '' yes 11 "$rows"
}

tui_supported() { [[ -t 0 && -t 1 && ${TERM:-dumb} != dumb ]]; }
tui_end() {
    if [[ -n ${UI_WORKER:-} ]]; then kill "$UI_WORKER" 2>/dev/null || true; fi
    if [[ -n ${UI_COMPONENT_WORKER:-} ]]; then kill "$UI_COMPONENT_WORKER" 2>/dev/null || true; fi
    if [[ -n ${UI_CACHE:-} ]]; then rm -rf -- "$UI_CACHE"; fi
    if [[ ${UI_ACTIVE:-} == yes ]]; then printf '\e[r\e[0m\e[?25h\e[?1049l'; fi
    UI_ACTIVE=''
}
tui_begin() {
    if [[ ${UI_ACTIVE:-} == yes ]]; then return; fi
    UI_ACTIVE=yes
    printf '\e[?1049h\e[2J\e[H'
    trap tui_end EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'UI_RESIZE=1' WINCH
}
tui_check_updates() {
    local channel=$1
    [[ -n $channel ]] || return 0
    if [[ -n ${UI_WORKER:-} ]] && kill -0 "$UI_WORKER" 2>/dev/null; then return; fi
    UI_NEXT_CHECK=$((SECONDS + 180))
    (
        local tag='!'
        if tag=$(fetch_release_tag "$channel" 2>/dev/null); then
            [[ $tag == v* ]] && valid_version "${tag#v}" || tag='!'
        else
            tag='!'
        fi
        printf '%s\n' "$tag" > "$UI_CACHE/next" && mv -f -- "$UI_CACHE/next" "$UI_CACHE/tag"
    ) </dev/null >/dev/null 2>&1 &
    UI_WORKER=$!
}
check_component_updates() {
    local component=$1
    component_status "$component" > "$UI_CACHE/$component.next" &&
        mv -f -- "$UI_CACHE/$component.next" "$UI_CACHE/$component"
}
tui_check_components() {
    if [[ -n ${UI_COMPONENT_WORKER:-} ]] && kill -0 "$UI_COMPONENT_WORKER" 2>/dev/null; then return; fi
    UI_NEXT_COMPONENT_CHECK=$((SECONDS + 180))
    (
        check_component_updates shop &
        check_component_updates cabinet &
        check_component_updates page &
        wait
    ) </dev/null >/dev/null 2>&1 &
    UI_COMPONENT_WORKER=$!
}
component_dashboard_state() {
    local shop_installed=$1 shop_latest=$2 cabinet_installed=$3 cabinet_latest=$4
    SHOP_DISPLAY=$(component_version_text "$shop_installed" "$shop_latest")
    CABINET_DISPLAY=$(component_version_text "$cabinet_installed" "$cabinet_latest")
    PAGE_DISPLAY=$(component_version_text "${5:--}" "${6:--}")
    COMPONENT_NOTICE=''
    if component_newer "$shop_installed" "$shop_latest" || component_newer "$cabinet_installed" "$cabinet_latest" ||
        component_newer "${5:--}" "${6:--}"; then
        COMPONENT_NOTICE=yes
    fi
}
tui_dimensions() {
    local rows cols
    read -r rows cols <<< "$(stty size 2>/dev/null || true)"
    [[ $rows =~ ^[1-9][0-9]*$ ]] || rows=24
    [[ $cols =~ ^[1-9][0-9]*$ ]] || cols=80
    printf '%s %s\n' "$rows" "$cols"
}
# Keep this renderer in install.sh: 0.0.5 extracts a fixed set of release files.
# Only stdout/stderr are formatted. Bash still reads answers from the terminal.
tui_console() {
    local action=$1 rows=$2 cols=$3 title=$4 header mode=color
    local border='' ink='' muted='' mint='' gold='' highlight='' reset='' heading='' bar='' red=''
    shift 4
    if [[ ! -t 1 || ${TERM:-dumb} == dumb ]] && [[ ${FORCE_COLOR:-} != 1 ]]; then mode=plain; fi
    dashboard_palette "$mode"
    header=$(dashboard "$((cols-1))" "$1" "$2" "$3" "$4" "$5" "$mode" "$title" "${COMPONENT_NOTICE:-}")
    python3 -u -c "$(cat <<'PY'
import os
import re
import select
import subprocess
import sys
import time
import unicodedata
from collections import deque

(entry, action, rows, cols, title, header, demo, border, ink, muted, mint,
 gold, blue, red, reset) = sys.argv[1:]
logs = action == "6"
sample = demo == "yes"
history = deque(maxlen=2000)
ansi = re.compile(r'\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\a\x1b]*(?:\a|\x1b\\)?)')
access = re.compile(r'\[(?:[^] ]+:)?(\d\d:\d\d:\d\d)[^]]*\]\s+"([A-Z]+) ([^ ]+) HTTP/[^"]+"\s+(\d{3})\b')
prefix = re.compile(r'^([\w.-]+)\s*\|\s*(.*)')
stamp = re.compile(r'^(?:\d{4}-\d\d-\d\d[T ])?(\d\d:\d\d:\d\d)(?:[.,]\d+)?(?:Z|[+-]\d\d:\d\d)?\s+')
level = re.compile(r'\b(ERROR|CRITICAL|EXCEPTION|FATAL|WARN(?:ING)?|INFO|DEBUG|TRACE)\b', re.I)
names = {"remnashop": "Магазин", "cabinet": "Кабинет", "admin-api": "API",
         "telegram": "Telegram", "db": "PostgreSQL", "redis": "Redis",
         "scheduler": "Scheduler", "worker": "Worker"}

def clean(line):
    line = ansi.sub('', line).expandtabs(2)
    return ''.join(c for c in line if unicodedata.category(c) not in ('Cc', 'Cf', 'Cs')).strip()

def service(name):
    key = re.sub(r'-\d+$', '', name.removeprefix('remnashop-'))
    return names.get(key, key)

def record(line):
    # Keep the complete sanitized line for the details view.
    clock, unit, status, tone, body = '—', 'Система', 'INFO', 'info', line
    if logs:
        match = prefix.match(line)
        if match:
            unit, body = service(match[1]), match[2]
        when = stamp.match(body)
        if when:
            clock, body = when[1], body[when.end():]
        request = access.search(body)
        if request:
            clock, method, path, status = request.groups()
            body = method + ' ' + path.partition('?')[0]
            tone = 'error' if status >= '500' else 'warn' if status >= '400' else 'ok'
            return clock, unit, status, tone, body, line
    match = level.search(body)
    if match:
        status = match[1].upper()
        if status in ('ERROR', 'CRITICAL', 'FATAL', 'EXCEPTION'):
            status, tone = 'ERROR', 'error'
        elif status.startswith('WARN'):
            status, tone = 'WARN', 'warn'
        if logs and match.start() < 3:
            body = body[match.end():].lstrip(' ]:|-') or status
    elif re.search(r'не удалось|ошибк|не подтверждён|не найден|недоступен|failed|unhealthy|traceback|denied|не ответил|не завершена', body, re.I):
        status, tone = 'ERROR', 'error'
    elif re.search(r'\b(OK|healthy|started|running|done|created)\b|копия создана', body, re.I):
        status, tone = 'OK', 'ok'
    elif re.match(r'^\d+\. ', body):
        tone = 'choice'
    elif ' → ' in body:
        tone = 'update'
    return clock, unit, status, tone, body, line

def cells(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ('W','F') else 1

def chunks(text, width):
    start = used = 0
    for i, ch in enumerate(text):
        n = cells(ch)
        if used+n > width:
            yield text[start:i]
            start, used = i, 0
        used += n
    yield text[start:]

def fit(text, width):
    part = next(chunks(text, width))
    if len(part) < len(text):
        part = next(chunks(text, width-1)) + '…'
    return part + ' ' * (width - sum(map(cells, part)))

def dimensions():
    if sample:
        return int(cols), int(rows)
    size = os.get_terminal_size(1)
    return size.columns or int(cols), size.lines or int(rows)

tones = dict(info=muted, choice=mint, update=gold, ok=mint, warn=gold, error=red)
offset = 0
issues = details = False
sections = {'5':'ДИАГНОСТИКА', '6':'ЖУРНАЛ', '7':'ПЕРЕЗАПУСК', '8':'РЕЗЕРВНАЯ КОПИЯ',
            '9':'КАНАЛ И ВЕРСИЯ', 'u':'ОБНОВЛЕНИЯ', 's':'СТРАНИЦА ПОДПИСКИ',
            'init':'КАНАЛ УСТАНОВЩИКА', '4':'ПРОКСИ И HTTPS'}
def draw(done=None, prompt=''):
    global offset
    columns, height = dimensions()
    w = max(24, min(columns-1, 112))
    inner = w-2
    room = inner-4
    def box(content):
        return border+'│'+content+border+'│'+reset
    def row(text, color=ink):
        return box(color+fit('  '+text, inner))
    def rule(left, right):
        return border+left+'─'*inner+right+reset
    top = header.splitlines()
    if w != min(int(cols)-1,112) or w < 28 or height < 19:
        top = [rule('╭','╮'),row(title,mint),rule('╰','╯')] if height >= 12 else []
    elif height < len(top)+16:
        # Keep the branding and action, leaving room for options and prompts.
        top = top[:2] + [rule('├','┤'),row(title,ink),rule('╰','╯')]
    lines = []
    count = sum(r[3] in ('warn','error') for r in history)
    section = sections.get(action,'ХОД ОПЕРАЦИИ')
    if logs:
        section = 'ПОДРОБНО' if details else 'ЖУРНАЛ'
        if issues:
            section += ' · ПРОБЛЕМЫ'
    stats = f'Записей {len(history)}    Проблем {count}' if logs else ''
    if len(section)+len(stats)+2 > room:
        stats = ''
    lines.append(box(blue+'  '+fit(section,room-len(stats))+muted+stats+'  '))
    if logs and not details:
        fields = [('ВРЕМЯ',10), ('СЕРВИС',14), ('СТАТУС',8)]
        if room < 51:
            fields = fields[1:]
        if room < 34:
            fields = [('СЕРВИС',10), ('КОД',6)]
        if room < 25:
            fields = []
        lines.append(row(''.join(fit(k,n) for k,n in fields)+'СООБЩЕНИЕ', muted))
    if height >= 11:
        lines.append(rule('├','┤'))
    body = []
    for clock, unit, status, tone, msg, full in history:
        color = tones[tone]
        if logs and issues and tone not in ('warn','error'):
            continue
        if logs and not details:
            values = [clock, unit, status][-len(fields):] if fields else []
            styles = [muted, ink, color][-len(fields):] if fields else []
            lead = ''.join(c+fit(v,n) for (_,n),v,c in zip(fields,values,styles))
            text = msg if fields else f'{unit} {status} {msg}'
            body.append(box('  '+lead+ink+fit(text,room-sum(n for _,n in fields))+'  '))
        elif logs:
            for i, part in enumerate(chunks(full,room-2)):
                body.append(row(('› ' if not i else '  ')+part, color if not i else muted))
        else:
            marker = {'ok':'+', 'warn':'!', 'error':'!', 'choice':'›','update':'↑'}.get(tone,'·')
            for i, part in enumerate(chunks(msg,room-2)):
                body.append(box('  '+color+(marker if not i else ' ')+' '+(ink if tone=='info' else color)+fit(part,room-2)+'  '))
    if not body:
        empty = 'Проблем не найдено' if issues else 'Нет записей' if done is not None else 'Ожидание данных…'
        body.append(row(empty,muted))
    question = list(chunks(prompt,room)) if prompt else []
    footer = []
    if done is not None:
        result = 'Готово' if done == 0 else f'Ошибка · код {done}'
        if height >= 11:
            footer.append(rule('├','┤'))
        if logs and height >= 13:
            keys = ('E Все' if issues else 'E Проблемы')+'   '+('D Кратко' if details else 'D Подробно')
            footer.append(row(keys if room >= len(keys) else 'E Фильтр  D Вид', blue))
        keys = '↑↓ PgUp PgDn   Enter — вернуться в меню' if room >= 58 else '↑↓  Enter Назад'
        if len(result)+len(keys)+2 > room:
            keys = 'Enter'
        footer.append(box('  '+(mint if done == 0 else red)+fit(result,room-len(keys))+muted+keys+'  '))
    elif question:
        footer = [row(part,blue) for part in question]
        footer.append(row('› ',mint))
    else:
        footer = [row('Выполняется…',muted)]
    available = max(1,height-len(top)-len(lines)-len(footer)-2)
    offset = max(0,min(offset,len(body)-available))
    end = len(body)-offset
    start = max(0,end-available)
    if start or offset:
        label = f' {start+1}–{end} / {len(body)} '
        if logs and count and room > 52:
            label = f'Проблем {count}   '+label
        if len(label)+len(section)+2 <= room:
            lines[0] = box('  '+blue+fit(section,room-len(label))+muted+label+'  ')
    shown = body[start:end]
    if not sample:
        shown += [row('')]*(available-len(shown))
    frame = top + [rule('╭','╮')] + lines + shown + footer + [rule('╰','╯')]
    if sample:
        print('\n'.join(frame))
    else:
        # Keep the input cursor inside the panel. Native Bash read -s owns echo.
        screen = '\033[?25l\033[H'+'\r\n'.join(frame)+'\033[J'
        if prompt:
            screen += f'\033[{len(frame)-1};6H\033[?25h'
        sys.stdout.write(screen)
    return available

def consume(stream):
    last = 0
    for raw in iter(lambda: stream.readline(16384), b''):
        line = raw.decode('utf-8','replace')
        if not sample and not logs and line.startswith('\x1e'):
            draw(prompt=clean(line))
            last = 0
            continue
        text = clean(line)
        if not text:
            continue
        history.append(record(text))
        if not sample and time.monotonic()-last > .12:
            draw()
            last = time.monotonic()

def review(code):
    import termios
    import tty
    old = termios.tcgetattr(0)
    try:
        tty.setcbreak(0)
        global offset, issues, details
        while True:
            size = dimensions()
            page = draw(code)
            while size == dimensions() and not select.select([0],[],[],.25)[0]:
                pass
            if size != dimensions():
                continue
            key = os.read(0,1)
            if key in (b'',b'\r',b'\n',b'0',b'q',b'Q'):
                break
            if key == b'\x1b':
                for _ in range(12):
                    if not select.select([0],[],[],.15)[0]:
                        break
                    key += os.read(0,1)
                    if len(key)>2 and 64 <= key[-1] <= 126:
                        break
            if key in (b'\x1b[A',b'\x1bOA'): offset += 1
            if key in (b'\x1b[B',b'\x1bOB'): offset -= 1
            if key == b'\x1b[5~': offset += page
            if key == b'\x1b[6~': offset -= page
            if key in (b'\x1b[H',b'\x1bOH'): offset = sys.maxsize
            if key in (b'\x1b[F',b'\x1bOF'): offset = 0
            if logs and key.lower() == b'e':
                issues, offset = not issues, 0
            if logs and key.lower() == b'd':
                details, offset = not details, 0
    finally:
        termios.tcsetattr(0,termios.TCSANOW,old)
        sys.stdout.write('\033[r\033[?25h')

if sample:
    consume(sys.stdin.buffer)
    draw(0)
else:
    # Disable the terminal scroll region before redrawing a complete frame.
    sys.stdout.write('\033[r\033[2J')
    draw()
    cmd = ['bash',entry,'--action',action]
    env = dict(os.environ, RS_CONSOLE='1', COMPOSE_ANSI='never', COMPOSE_PROGRESS='plain')
    try:
        with subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,env=env) as process:
            consume(process.stdout)
            code = process.wait()
        if action != 'init' or code:
            review(code)
        # Menu actions report the status in the review panel, then return to
        # the caller. First setup must propagate a failed channel selection.
        sys.exit(code if action == 'init' else 0)
    except KeyboardInterrupt:
        sys.exit(130)
PY
)" "$ENTRY" "$action" "$rows" "$cols" "$title" "$header" "${UI_PREVIEW:-no}" \
        "$border" "$ink" "$muted" "$mint" "$gold" "$heading" "$red" "$reset"
}

tui_sample() {
    case $1 in
        logs)
            cat <<'SAMPLE'
remnashop-db | 2026-12-30T12:41:06Z INFO Database ready
remnashop-worker | 2026-12-30T12:41:09Z INFO Задача выполнена
remnashop-telegram | 2026-12-30T12:41:11Z INFO Вебхук зарегистрирован
remnashop-cabinet | 192.0.2.1 - - [30/Dec/2026:12:41:13 +0000] "GET /api/auth/methods HTTP/1.1" 200 884 "-" "Example"
remnashop-cabinet | 192.0.2.1 - - [30/Dec/2026:12:41:14 +0000] "GET /favicon.ico HTTP/1.1" 404 52 "-" "Example"
remnashop | 2026-12-30T12:41:17Z WARN Повторная попытка подключения
remnashop-cabinet | 192.0.2.1 - - [30/Dec/2026:12:41:20 +0000] "GET /api/plans/catalog HTTP/1.1" 200 3855 "-" "Example"
SAMPLE
            ;;
        check)
            printf '%s\n' 'remnashop                Up 3 hours (healthy)' 'remnashop-db             Up 3 hours (healthy)' \
                'remnashop-cabinet        Up 3 hours (healthy)' 'Кабинет: HTTPS и API OK — https://web.example.com/' \
                'Панель: HTTPS OK — https://shop.example.com/' 'Telegram webhook: OK' 'Telegram pending updates: 0'
            ;;
    esac
}
tui_preview_action() {
    local rows=32 cols=97 action UI_PREVIEW=yes COMPONENT_NOTICE='' PAGE_DISPLAY=v1.1.1 channel=stable
    if [[ -t 1 ]]; then read -r rows cols <<< "$(tui_dimensions)"; fi
    if [[ $VERSION == *-* ]]; then channel=prerelease; fi
    case $1 in logs) action=6 ;; check) action=5 ;; *) die 'Укажите logs или check.' ;; esac
    tui_sample "$1" | tui_console "$action" "$rows" "$cols" "${MENU_ITEMS[action]}" "$VERSION" "$channel" v1.3.1 v1.3.1 'Версия актуальна'
}

tui_open_action() {
    local title=$1 rows=$2 cols=$3 version=$4 channel=$5 shop_version=$6 cabinet_version=$7 notice=$8
    local header first_line
    header=$(dashboard "$((cols - 1))" "$version" "$channel" "${shop_version:-—}" "${cabinet_version:-—}" "$notice" color "$title" "${COMPONENT_NOTICE:-}")
    first_line=$(printf '%s\n' "$header" | wc -l)
    first_line=$((first_line + 2))
    printf '\e[r\e[?25h\e[2J\e[H%s\n\n' "$header"
    if ((rows > first_line + 3)); then
        printf '\e[%s;%sr\e[%s;1H' "$first_line" "$rows" "$first_line"
    fi
}
tui_dispatch() {
    local action=$1 title
    shift
    case $action in u) title=${MENU_ITEMS[10]} ;; s) title=${MENU_ITEMS[11]} ;; *) title=${MENU_ITEMS[action]} ;; esac
    if command -v python3 >/dev/null; then
        if ! tui_console "$action" "$1" "$2" "$title" "${@:3}"; then
            read -rp 'Не удалось отобразить результат. Enter — вернуться в меню ' _ || true
        fi
        return
    fi
    tui_open_action "$title" "$@"
    if COMPOSE_ANSI=never COMPOSE_PROGRESS=plain bash "$ENTRY" --action "$action"; then
        printf '\nЗавершено.\n'
    else
        printf '\nОперация завершилась ошибкой. См. сообщение выше.\n'
    fi
    read -rp 'Enter — вернуться в меню ' _ || true
    printf '\e[r'
}
tui_channel_menu() {
    local rows cols PAGE_DISPLAY
    PAGE_DISPLAY=$(local_version_text page)
    tui_begin
    read -r rows cols <<< "$(tui_dimensions)"
    tui_dispatch 9 "$rows" "$cols" "$(active_version)" "$(read_channel)" \
        "$(local_version_text shop)" "$(local_version_text cabinet)" 'Управление каналом'
}
exec_active_installer() {
    local active
    active=$(readlink -f "$INSTALLER_LINK" 2>/dev/null || true)
    if [[ $active == "$DATA/releases/"*/install.sh && -x $active && $active != "$ENTRY" ]]; then
        tui_end
        exec bash "$active"
    fi
}
# Consume the whole CSI/SS3 sequence so digits inside e.g. Delete cannot
# accidentally invoke a numbered action. A lone Escape is ignored.
tui_arrow() {
    local token i
    IFS= read -rsn1 -t 0.15 token || return 0
    [[ $token == '[' || $token == O ]] || return 0
    for ((i=0;i<16;i++)); do
        IFS= read -rsn1 -t 0.15 token || return 0
        case $token in
            A) cursor=$(((cursor + ${#MENU_ORDER[@]} - 1) % ${#MENU_ORDER[@]})); return ;;
            B) cursor=$(((cursor + 1) % ${#MENU_ORDER[@]})); return ;;
            H) cursor=0; return ;;
            F) cursor=$((${#MENU_ORDER[@]} - 1)); return ;;
            [0-9\;?]) ;;
            *) return ;;
        esac
    done
}
tui_run() {
    local channel='' version key read_status cursor=0 frame idx cols=80 rows=24 next_channel
    local tag='' rendered state shop_installed='…' shop_latest='-' cabinet_installed='…' cabinet_latest='-'
    local page_installed='…' page_latest='-' PAGE_DISPLAY SHOP_DISPLAY CABINET_DISPLAY COMPONENT_NOTICE
    tui_begin
    UI_CACHE=$(mktemp -d)
    UI_RESIZE=1
    UI_NEXT_CHECK=0
    UI_NEXT_COMPONENT_CHECK=0
    while true; do
        next_channel=$(read_channel)
        if [[ $next_channel != "$channel" ]]; then
            if [[ -n ${UI_WORKER:-} ]]; then kill "$UI_WORKER" 2>/dev/null || true; fi
            UI_WORKER=''
            UI_NEXT_CHECK=0
            channel=$next_channel
            tag=''
            rm -f -- "$UI_CACHE/tag"
        fi
        version=$(active_version)
        rendered='?'
        while true; do
            if ((SECONDS >= UI_NEXT_CHECK)) && [[ -n $channel ]]; then tui_check_updates "$channel"; fi
            if ((SECONDS >= UI_NEXT_COMPONENT_CHECK)); then tui_check_components; fi
            if [[ -s $UI_CACHE/tag ]]; then read -r tag < "$UI_CACHE/tag" || true; fi
            if [[ -s $UI_CACHE/shop ]]; then read -r shop_installed shop_latest < "$UI_CACHE/shop" || true; fi
            if [[ -s $UI_CACHE/cabinet ]]; then read -r cabinet_installed cabinet_latest < "$UI_CACHE/cabinet" || true; fi
            if [[ -s $UI_CACHE/page ]]; then read -r page_installed page_latest < "$UI_CACHE/page" || true; fi
            state="$cursor $tag $shop_installed $shop_latest $cabinet_installed $cabinet_latest $page_installed $page_latest"
            if [[ ${UI_RESIZE:-} == 1 ]]; then
                read -r rows cols <<< "$(tui_dimensions)"
                UI_RESIZE=0
                rendered='?'
            fi
            if [[ $state != "$rendered" ]]; then
                component_dashboard_state "$shop_installed" "$shop_latest" "$cabinet_installed" "$cabinet_latest" "$page_installed" "$page_latest"
                frame=$(dashboard "$((cols - 1))" "$version" "$channel" "$SHOP_DISPLAY" "$CABINET_DISPLAY" \
                    "$(dashboard_notice "$channel" "$version" "$tag")" color '' "$COMPONENT_NOTICE" "${MENU_ORDER[cursor]}" "$rows")
                printf '\e[?25l\e[H%s\e[J' "$frame"
                rendered=$state
            fi
            if IFS= read -rsn1 -t 1 key; then
                case $key in
                    $'\e') tui_arrow; continue ;;
                    ''|$'\r') key=${MENU_ITEMS[MENU_ORDER[cursor]]:0:1} ;;
                esac
                case $key in
                    0) return 0 ;;
                    [1-9uUsS])
                        for idx in "${!MENU_ORDER[@]}"; do
                            if [[ ${MENU_ITEMS[MENU_ORDER[idx]]:0:1} == "${key^^}" ]]; then cursor=$idx; break; fi
                        done
                        tui_dispatch "${key,,}" "$rows" "$cols" "$version" "$channel" "$SHOP_DISPLAY" "$CABINET_DISPLAY" \
                            "$(dashboard_notice "$channel" "$version" "$tag")"
                        UI_NEXT_COMPONENT_CHECK=0
                        exec_active_installer
                        break
                        ;;
                esac
            else
                read_status=$?
                if ((read_status <= 128)); then return 0; fi
            fi
        done
    done
}
entrypoint() {
    local option rows cols UI_PLAIN_INPUT=no
    local shop_installed shop_latest cabinet_installed cabinet_latest page_installed page_latest PAGE_DISPLAY SHOP_DISPLAY CABINET_DISPLAY COMPONENT_NOTICE
    case ${1:-} in
        --version) say "$VERSION"; return ;;
        --preview)
            if [[ -n ${2:-} ]]; then tui_preview_action "$2"; else menu_text; fi
            return ;;
        --check) host_checks; return ;;
        --detect) find_installation; show_installation; return ;;
        --owner) need_root; find_installation; need_shop; setup_owner; return ;;
        --register) need_root; register_version "$ROOT" "$VERSION"; return ;;
        --channel)
            if tui_supported; then tui_channel_menu; else run_action 9; fi
            return
            ;;
        --action) run_action "${2:-}"; return ;;
        --help|-h) say "Usage: $0 [--version|--preview [logs|check]|--check|--detect|--owner|--register|--channel]"; return ;;
        '') ;;
        *) die 'Неизвестный параметр. См. --help.' ;;
    esac
    if [[ -z $(read_channel) ]]; then
        need_root
        if tui_supported; then
            tui_begin
            read -r rows cols <<< "$(tui_dimensions)"
            PAGE_DISPLAY=$(local_version_text page)
            if command -v python3 >/dev/null; then
                tui_console init "$rows" "$cols" 'Выбор канала' "$VERSION" '' \
                    "$(local_version_text shop)" "$(local_version_text cabinet)" 'Канал не выбран' || return 1
            else
                tui_open_action 'Выбор канала' "$rows" "$cols" "$VERSION" '' \
                    "$(local_version_text shop)" "$(local_version_text cabinet)" 'Канал не выбран'
            fi
        fi
        if [[ -z $(read_channel) ]] && ! initialize_channel; then
            if tui_supported; then read -rp 'Enter — закрыть установщик ' _ || true; fi
            return 1
        fi
    fi
    exec_active_installer
    if tui_supported; then tui_run; return; fi
    UI_PLAIN_INPUT=yes
    while true; do
        read -r shop_installed shop_latest < <(component_status shop)
        read -r cabinet_installed cabinet_latest < <(component_status cabinet)
        read -r page_installed page_latest < <(component_status page)
        component_dashboard_state "$shop_installed" "$shop_latest" "$cabinet_installed" "$cabinet_latest" "$page_installed" "$page_latest"
        dashboard 92 "$(active_version)" "$(read_channel)" "$SHOP_DISPLAY" "$CABINET_DISPLAY" 'Установщик — пункт 9' plain '' "$COMPONENT_NOTICE"
        find_installation
        show_installation
        read -rp 'Выберите пункт: ' option || return 0
        if [[ $option == 0 ]]; then return 0; fi
        if [[ $option =~ ^[1-9uUsS]$ ]]; then
            if ! bash "$ENTRY" --action "${option,,}"; then say 'Действие завершилось ошибкой. Проверьте сообщение выше.'; fi
        else
            say 'Введите 0–9, S или U.'
        fi
        read -rp 'Enter — вернуться в меню ' _ || return 0
        exec_active_installer
    done
}
run_action() {
    need_root
    if [[ $1 == init ]]; then initialize_channel; return; fi
    mkdir -p -- "$DATA"
    exec 9>"$DATA/operation.lock"
    flock -n 9 || die 'В другом окне уже выполняется операция.'
    find_installation
    case $1 in
        1)
            if ! shop_exists && ! cabinet_exists; then
                host_checks || die 'Хост не подходит для установки.'
                deps
            fi
            install_stack
            ;;
        2) need_docker; need_shop; add_cabinet ;;
        3) need_docker; need_shop; reconfigure_panel ;;
        4) need_shop; setup_proxy ;;
        5) need_docker; need_shop; check_stack ;;
        6)
            need_docker; need_shop
            local -a opts=()
            if [[ ${RS_CONSOLE:-} == 1 ]]; then opts=(--no-color --timestamps); fi
            shop_services logs "${opts[@]}" --tail 60
            if cabinet_exists; then cabinet logs "${opts[@]}" --tail 30 remnashop-cabinet; fi
            ;;
        7) need_docker; need_shop; restart_stack ;;
        8) need_docker; need_shop; backup_stack ;;
        9) update_installer ;;
        s) need_docker; subscription_menu ;;
        u) need_docker; update_components ;;
        *) die 'Неизвестное действие.' ;;
    esac
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then entrypoint "$@"; fi
