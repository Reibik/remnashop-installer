#!/usr/bin/env bash
set -Eeuo pipefail

VERSION=0.0.5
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
read_domain() {
    local value
    read -rp "$1: " value
    valid_domain "$value" || die 'Введите домен без https://, пути и порта.'
    printf '%s\n' "${value,,}"
}
confirm() {
    local answer
    read -rp "$1 [y/N]: " answer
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
dashboard() {
    local width=$1 version=$2 channel=$3 shop_version=$4 cabinet_version=$5 notice=$6
    local page=${8:-} component_updates=${9:-} selected=${10:-0} height=${11:-24}
    local border='' ink='' muted='' mint='' gold='' highlight='' reset='' heading='' bar=''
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
    if [[ ${7:-} == color && -z ${NO_COLOR:-} ]]; then
        reset=$'\e[0m'
        if [[ ${COLORTERM:-} == truecolor || ${COLORTERM:-} == 24bit ]]; then
            bar=$'\e[0;48;2;14;25;40m'
            border=$bar$'\e[38;2;56;91;107m'
            ink=$bar$'\e[38;2;225;235;244m'
            muted=$bar$'\e[38;2;154;180;201m'
            mint=$bar$'\e[1;38;2;87;225;190m'
            gold=$bar$'\e[1;38;2;255;204;105m'
            heading=$bar$'\e[1;38;2;142;188;255m'
            highlight=$'\e[0;1;38;2;8;38;43;48;2;100;230;196m'
        elif [[ ${TERM:-} == *256color* ]]; then
            bar=$'\e[0;48;5;234m'
            border=$bar$'\e[38;5;66m'
            ink=$bar$'\e[38;5;255m'
            muted=$bar$'\e[38;5;152m'
            mint=$bar$'\e[1;38;5;85m'
            gold=$bar$'\e[1;38;5;222m'
            heading=$bar$'\e[1;38;5;111m'
            highlight=$'\e[0;1;38;5;234;48;5;85m'
        else
            border=$'\e[0;36m'; ink=$reset; muted=$reset; mint=$'\e[1;36m'
            gold=$'\e[1;33m'; heading=$'\e[1;34m'; highlight=$'\e[0;1;7m'
        fi
    fi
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
        --preview) menu_text; return ;;
        --check) host_checks; return ;;
        --detect) find_installation; show_installation; return ;;
        --owner) need_root; find_installation; need_shop; setup_owner; return ;;
        --register) need_root; register_version "$ROOT" "$VERSION"; return ;;
        --channel)
            if tui_supported; then tui_channel_menu; else run_action 9; fi
            return
            ;;
        --action) run_action "${2:-}"; return ;;
        --help|-h) say "Usage: $0 [--version|--preview|--check|--detect|--owner|--register|--channel]"; return ;;
        '') ;;
        *) die 'Неизвестный параметр. См. --help.' ;;
    esac
    if [[ -z $(read_channel) ]]; then
        need_root
        if tui_supported; then
            tui_begin
            read -r rows cols <<< "$(tui_dimensions)"
            PAGE_DISPLAY=$(local_version_text page)
            tui_open_action 'Выбор канала' "$rows" "$cols" "$VERSION" '' \
                "$(local_version_text shop)" "$(local_version_text cabinet)" 'Канал не выбран'
        fi
        if ! initialize_channel; then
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
        6) need_docker; need_shop; shop_services logs --tail 60; if cabinet_exists; then cabinet logs --tail 30 remnashop-cabinet; fi ;;
        7) need_docker; need_shop; restart_stack ;;
        8) need_docker; need_shop; backup_stack ;;
        9) update_installer ;;
        s) need_docker; subscription_menu ;;
        u) need_docker; update_components ;;
        *) die 'Неизвестное действие.' ;;
    esac
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then entrypoint "$@"; fi
