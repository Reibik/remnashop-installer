#!/usr/bin/env bash
set -Eeuo pipefail

VERSION=0.0.2-rc.1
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
menu_text() {
    cat <<MENU
╭──────────────────────────────────────────╮
│          REMNASHOP INSTALLER             │
│          Release $VERSION             │
╰──────────────────────────────────────────╯

 1. Установить Remnashop и веб-кабинет
 2. Добавить кабинет к Remnashop
 3. Настроить подключение к Remnawave
 4. Настроить или проверить прокси и HTTPS
 5. Проверить сервисы и вебхуки
 6. Посмотреть логи
 7. Перезапустить Remnashop
 8. Сделать резервную копию
 9. Проверить и обновить установщик
 0. Выход
MENU
}
entrypoint() {
    local option active
    case ${1:-} in
        --version) say "$VERSION"; return ;;
        --preview) menu_text; return ;;
        --check) host_checks; return ;;
        --detect) find_installation; show_installation; return ;;
        --owner) need_root; find_installation; need_shop; setup_owner; return ;;
        --register) need_root; register_version "$ROOT" "$VERSION"; return ;;
        --channel) run_action 9; return ;;
        --action) run_action "${2:-}"; return ;;
        --help|-h) say "Usage: $0 [--version|--preview|--check|--detect|--owner|--register|--channel]"; return ;;
        '') ;;
        *) die 'Неизвестный параметр. См. --help.' ;;
    esac
    if [[ -z $(read_channel) ]]; then
        need_root
        initialize_channel || return
    fi
    active=$(readlink -f "$INSTALLER_LINK" 2>/dev/null || true)
    if [[ $active == "$DATA/releases/"*/install.sh && -x $active && $active != "$ENTRY" ]]; then
        exec bash "$active"
    fi
    while true; do
        menu_text
        find_installation
        show_installation
        read -rp 'Выберите пункт: ' option || return 0
        if [[ $option == 0 ]]; then return 0; fi
        if [[ $option =~ ^[1-9]$ ]]; then
            if ! bash "$ENTRY" --action "$option"; then say 'Действие завершилось ошибкой. Проверьте сообщение выше.'; fi
        else
            say 'Введите число от 0 до 9.'
        fi
        read -rp 'Enter — вернуться в меню ' _ || return 0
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
        *) die 'Неизвестное действие.' ;;
    esac
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then entrypoint "$@"; fi
