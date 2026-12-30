#!/usr/bin/env bash
set -Eeuo pipefail

VERSION=0.0.4-rc.1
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
    '1. Установить Remnashop и веб-кабинет'
    '2. Добавить кабинет к Remnashop'
    '3. Настроить подключение к Remnawave'
    '4. Настроить или проверить прокси и HTTPS'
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
dashboard_cell() {
    local width=$1 value=$2
    value=${value:0:width}
    printf '%s%*s' "$value" "$((width - ${#value}))" ''
}
dashboard_row() {
    local width=$1 value=$2
    printf '%s│%s' "$dim" "$reset"
    dashboard_cell "$width" "$value"
    printf '%s│%s\n' "$dim" "$reset"
}
dashboard() {
    local width=$1 version=$2 channel=$3 shop_version=$4 cabinet_version=$5 notice=$6
    local page=${8:-} component_updates=${9:-} inner left=44 right rule i title=' REMNASHOP / INSTALLER '
    local accent='' dim='' reset='' signal='' warning='' item update_item=''
    ((width >= 28)) || width=28
    ((width <= 106)) || width=106
    inner=$((width - 2))
    right=$((inner - left - 1))
    if [[ ${7:-} == color && -z ${NO_COLOR:-} ]]; then
        accent=$'\e[1;36m'; dim=$'\e[36m'; reset=$'\e[0m'
        warning=$'\e[1;33m'
        if [[ $notice == Доступна* ]]; then signal=$warning; else signal=$accent; fi
    fi
    case $channel in stable) channel=Release ;; prerelease) channel=Pre-release ;; *) channel='—' ;; esac
    local -a status=(
        ' ВЕРСИИ'
        " Установщик  v$version"
        " Remnashop   $shop_version"
        " Кабинет     $cabinet_version"
        " Подписка    ${PAGE_DISPLAY:-—}"
        " Канал       $channel"
        ''
        " $notice"
    )
    local -a menu=()
    if [[ -n $page ]]; then
        menu=(' ОПЕРАЦИЯ' " $page")
    else
        menu=(' УПРАВЛЕНИЕ')
        for i in 1 2 3 4 5 6 7 8 9; do menu+=(" ${MENU_ITEMS[i]}"); done
        update_item=" ${MENU_ITEMS[10]}"
        if [[ $component_updates == yes ]]; then update_item=' U. ! Доступно обновление'; fi
        menu+=(" ${MENU_ITEMS[11]}" "$update_item" " ${MENU_ITEMS[0]}")
    fi
    printf -v rule '%*s' "$inner" ''
    rule=${rule// /─}
    printf '%s╭%s╮%s\n' "$dim" "$rule" "$reset"
    printf '%s│%s%s' "$dim" "$reset" "$accent"; dashboard_cell "$inner" "$title"; printf '%s%s│%s\n' "$reset" "$dim" "$reset"
    printf '%s├%s┤%s\n' "$dim" "$rule" "$reset"
    if ((right >= 28)); then
        for ((i=0;i<${#menu[@]} || i<${#status[@]};i++)); do
            item=${menu[i]:-}
            printf '%s│%s' "$dim" "$reset"
            if [[ $component_updates == yes && $item == "$update_item" ]]; then printf '%s' "$warning"; fi
            dashboard_cell "$left" "$item"
            printf '%s%s│%s' "$reset" "$dim" "$reset"
            if ((i == 7)); then printf '%s' "$signal"; fi
            if ((i >= 2 && i <= 4)) && [[ ${status[i]} == *' → '* ]]; then printf '%s' "$warning"; fi
            dashboard_cell "$right" "${status[i]:-}"
            printf '%s%s│%s\n' "$reset" "$dim" "$reset"
        done
    else
        for item in "${menu[@]}"; do
            dashboard_row "$inner" "$item"
            if [[ -n $page && ${#item} -gt $inner ]]; then dashboard_row "$inner" " ${item:inner}"; fi
        done
        if [[ -n $page ]]; then printf '%s├%s┤%s\n' "$dim" "$rule" "$reset"; fi
        for i in 1 2 3 4 5 7; do dashboard_row "$inner" "${status[i]}"; done
    fi
    printf '%s╰%s╯%s\n' "$dim" "$rule" "$reset"
}
menu_text() {
    dashboard 92 "$VERSION" '' '—' '—' 'Проверка при запуске'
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
    header=$(dashboard "$((cols - 1))" "$version" "$channel" "${shop_version:-—}" "${cabinet_version:-—}" "$notice" color "$title")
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
    local rows cols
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
tui_run() {
    local channel='' version key read_status cols=80 rows=24 next_channel
    local tag='' rendered state shop_installed='-' shop_latest='-' cabinet_installed='-' cabinet_latest='-'
    local page_installed='-' page_latest='-' PAGE_DISPLAY SHOP_DISPLAY CABINET_DISPLAY COMPONENT_NOTICE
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
            state="$tag $shop_installed $shop_latest $cabinet_installed $cabinet_latest $page_installed $page_latest"
            if [[ ${UI_RESIZE:-} == 1 ]]; then
                read -r rows cols <<< "$(tui_dimensions)"
                UI_RESIZE=0
                rendered='?'
            fi
            if [[ $state != "$rendered" ]]; then
                component_dashboard_state "$shop_installed" "$shop_latest" "$cabinet_installed" "$cabinet_latest" "$page_installed" "$page_latest"
                printf '\e[?25l\e[2J\e[H'
                dashboard "$((cols - 1))" "$version" "$channel" "$SHOP_DISPLAY" "$CABINET_DISPLAY" "$(dashboard_notice "$channel" "$version" "$tag")" color '' "$COMPONENT_NOTICE"
                say 'Клавиши 1–9, S, U — выбрать  ·  0 — выход'
                rendered=$state
            fi
            if IFS= read -rsn1 -t 1 key; then
                case $key in
                    0) return 0 ;;
                    [1-9uUsS])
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
    local option rows cols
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
