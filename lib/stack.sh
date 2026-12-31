#!/usr/bin/env bash

PAGE_SERVICE=remnawave-subscription-page
PAGE_REPO=ghcr.io/remnashop/subscription-page
PAGE_HOME=/opt/remnawave/subscription

APP_IMAGE=ghcr.io/remnashop/remnashop:v1.1.0
SHOP_PROJECT=''
CABINET_PROJECT=''
CABINET_DIR=''
SHOP_FILES=()
CABINET_FILES=()
MANAGED_IMAGE_HEADER='# Remnashop Installer managed images'

compose_file() {
    local directory=$1 service=$2 name
    for name in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
        if [[ -f $directory/$name ]] && grep -Eq "^[[:blank:]]+$service:[[:blank:]]*(#.*)?$" "$directory/$name"; then
            printf '%s\n' "$directory/$name"
            return
        fi
    done
    return 1
}
compose_files() {
    local file=$1 directory alt
    printf '%s\n' "$file"
    directory=${file%/*}
    for alt in "$directory"/{compose.override.yml,compose.override.yaml,docker-compose.override.yml,docker-compose.override.yaml}; do
        if [[ -f $alt ]]; then
            printf '%s\n' "$alt"
            break
        fi
    done
}
compose_labels() {
    local service=$1 info name path files
    local -a paths
    info=$(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.service"}}{{printf "\t"}}{{index .Config.Labels "com.docker.compose.project"}}{{printf "\t"}}{{index .Config.Labels "com.docker.compose.project.working_dir"}}{{printf "\t"}}{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$service" 2>/dev/null) || return 1
    IFS=$'\t' read -r name FOUND_PROJECT FOUND_DIR files <<< "$info"
    [[ $name == "$service" && $FOUND_PROJECT =~ ^[a-z0-9][a-z0-9_-]*$ && $FOUND_DIR == /* && -d $FOUND_DIR && -n $files ]] || return 1
    IFS=, read -ra paths <<< "$files"
    FOUND_FILES=()
    for path in "${paths[@]}"; do
        [[ $path == /* ]] || path="$FOUND_DIR/$path"
        [[ -f $path && -r $path ]] || return 1
        FOUND_FILES+=("$path")
    done
    ((${#FOUND_FILES[@]} > 0))
}
find_installation() {
    local file services
    SHOP=$SHOP_HOME
    SHOP_PROJECT=''
    SHOP_FILES=()
    CABINET_PROJECT=''
    CABINET_FILES=()
    if compose_labels remnashop; then
        SHOP=$FOUND_DIR
        SHOP_PROJECT=$FOUND_PROJECT
        SHOP_FILES=("${FOUND_FILES[@]}")
    elif file=$(compose_file "$SHOP" remnashop); then
        mapfile -t SHOP_FILES < <(compose_files "$file")
    fi
    CABINET_DIR="$SHOP/cabinet"
    if compose_labels remnashop-cabinet; then
        CABINET_DIR=$FOUND_DIR
        CABINET_PROJECT=$FOUND_PROJECT
        CABINET_FILES=("${FOUND_FILES[@]}")
    elif file=$(compose_file "$CABINET_DIR" remnashop-cabinet); then
        mapfile -t CABINET_FILES < <(compose_files "$file")
    elif (("${#SHOP_FILES[@]}")) &&
         services=$(shop --profile '*' config --services 2>/dev/null) &&
         grep -Fxq -- remnashop-cabinet <<< "$services"; then
        CABINET_DIR=$SHOP
        CABINET_PROJECT=$SHOP_PROJECT
        CABINET_FILES=("${SHOP_FILES[@]}")
    elif file=$(compose_file "$SHOP" remnashop-cabinet); then
        CABINET_DIR=$SHOP
        mapfile -t CABINET_FILES < <(compose_files "$file")
    fi
}
cabinet_dir() { printf '%s\n' "${CABINET_DIR:-$SHOP/cabinet}"; }
shop_exists() { ((${#SHOP_FILES[@]})) || compose_file "$SHOP" remnashop >/dev/null; }
cabinet_exists() { ((${#CABINET_FILES[@]})) || compose_file "$(cabinet_dir)" remnashop-cabinet >/dev/null; }
show_installation() {
    if shop_exists; then say "Remnashop найден: $SHOP."; else say 'Remnashop не обнаружен.'; fi
    if cabinet_exists; then say "Кабинет найден: $(cabinet_dir)."; else say 'Кабинет не обнаружен.'; fi
    if page_find; then say "Страница подписки найдена: $PAGE_DIR."; else say 'Compose страницы подписки не обнаружен.'; fi
}
append_managed_compose_files() {
    local directory=$1 component=$2 name override known
    local -n paths_to_extend=$3
    local -a components=("$component")
    if [[ $SHOP == "$CABINET_DIR" && $SHOP_PROJECT == "$CABINET_PROJECT" &&
        ${SHOP_FILES[0]:-} == "${CABINET_FILES[0]:-}" ]]; then
        components=(shop cabinet)
    fi
    for name in "${components[@]}"; do
        override="$directory/.remnashop-installer-$name-images.yml"
        for known in "${paths_to_extend[@]}"; do
            if [[ $known == "$override" ]]; then continue 2; fi
        done
        if [[ -f $override && ! -L $override ]] && grep -Fxq -- "$MANAGED_IMAGE_HEADER" "$override"; then
            paths_to_extend+=("$override")
        fi
    done
}
compose_project() {
    local directory=$1 project=$2 component=$3 path
    shift 3
    local -a flags=(--project-directory "$directory") files=()
    if [[ -n $project ]]; then flags+=(--project-name "$project"); fi
    while [[ $1 != -- ]]; do files+=("$1"); shift; done
    shift
    append_managed_compose_files "$directory" "$component" files
    for path in "${files[@]}"; do flags+=(-f "$path"); done
    if [[ -n ${COMPOSE_EXTRA_IMAGE_FILE:-} ]]; then flags+=(-f "$COMPOSE_EXTRA_IMAGE_FILE"); fi
    docker compose "${flags[@]}" "$@"
}
shop() {
    local file
    local -a files=("${SHOP_FILES[@]}")
    if ((${#files[@]} == 0)); then
        file=$(compose_file "$SHOP" remnashop) || return
        mapfile -t files < <(compose_files "$file")
    fi
    compose_project "$SHOP" "$SHOP_PROJECT" shop "${files[@]}" -- "$@"
}
cabinet() {
    local directory file
    local -a files=("${CABINET_FILES[@]}")
    directory=$(cabinet_dir)
    if ((${#files[@]} == 0)); then
        file=$(compose_file "$directory" remnashop-cabinet) || return
        mapfile -t files < <(compose_files "$file")
    fi
    compose_project "$directory" "$CABINET_PROJECT" cabinet "${files[@]}" -- "$@"
}
shop_services() {
    local services service
    local -a units=()
    services=$(shop config --services) || return
    while IFS= read -r service; do
        case $service in
            remnashop|remnashop-db|remnashop-redis|remnashop-telegram|remnashop-worker|remnashop-scheduler|remnashop-admin-api)
                units+=("$service")
                ;;
        esac
    done <<< "$services"
    ((${#units[@]})) || die 'В Compose не обнаружены сервисы Remnashop.'
    shop "$@" "${units[@]}"
}
read_panel() {
    local method release
    tui_read 'Remnawave: [1] HTTPS-домен, [2] локальная Docker-сеть (1): ' method
    PANEL_COOKIE=''
    case ${method:-1} in
        1)
            PANEL_HOST=$(read_domain 'Домен панели (без https://)')
            tui_read -s 'Cookie eGames key=value (Enter, если не используется): ' PANEL_COOKIE
            printf '\n'
            [[ -z $PANEL_COOKIE || $PANEL_COOKIE =~ ^[a-zA-Z0-9._-]+=[a-zA-Z0-9._~+%=/:-]+$ ]] || die 'Cookie должна быть в формате key=value.'
            ;;
        2)
            PANEL_HOST=remnawave
            docker network inspect "$NETWORK" >/dev/null 2>&1 || die "Сеть $NETWORK ещё не создана панелью."
            ;;
        *) die 'Неизвестный способ подключения.' ;;
    esac
    tui_read 'Версия Remnawave (как указано в панели, например 3.1.0): ' release
    [[ $release =~ ^v?3\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.-]+)?$ ]] || die 'Эта версия установщика рассчитана на Remnawave 3.x.'
    tui_read -s 'API-токен Remnawave: ' PANEL_TOKEN
    printf '\n'
    [[ $PANEL_TOKEN =~ ^[a-zA-Z0-9._~+%=/:-]{16,2048}$ ]] || die 'Недопустимый формат API-токена.'
    tui_read -s 'WEBHOOK_SECRET_HEADER с панели (от 32 букв/цифр): ' PANEL_SECRET
    printf '\n'
    [[ $PANEL_SECRET =~ ^[a-zA-Z0-9]{32,512}$ ]] || die 'Недопустимый формат секрета вебхука.'
    probe_panel
}
probe_panel() {
    local endpoint runner
    local -a command
    runner=$(cat <<'PY'
import json
import sys
import urllib.request

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

url, token, cookie = (sys.stdin.readline().rstrip("\n") for _ in range(3))
headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}
if cookie:
    headers["Cookie"] = cookie
if url.startswith("http:"):
    headers.update({"X-Forwarded-Proto": "https", "X-Forwarded-For": "127.0.0.1"})
try:
    with urllib.request.build_opener(NoRedirect()).open(urllib.request.Request(url, headers=headers), timeout=12) as res:
        data = json.load(res)
        if not isinstance(data.get("response"), dict):
            raise ValueError("unexpected response")
except Exception as error:
    print("API Remnawave: %s (%s)" % (type(error).__name__, getattr(error, "code", "HTTPS/JSON")), file=sys.stderr)
    sys.exit(1)
print("API Remnawave: HTTP 200, JSON подтверждён.")
PY
)
    if [[ $PANEL_HOST == remnawave ]]; then
        endpoint=http://remnawave:3000/api/system/stats
        docker pull "$APP_IMAGE" >/dev/null
        command=(docker run --rm --network "$NETWORK" -i --entrypoint python "$APP_IMAGE" -c "$runner")
    else
        endpoint="https://$PANEL_HOST/api/system/stats"
        command=(python3 -c "$runner")
    fi
    printf '%s\n' "$endpoint" "$PANEL_TOKEN" "$PANEL_COOKIE" | "${command[@]}"
}
write_panel() {
    local file=$1
    env_set "$file" REMNAWAVE_HOST "$PANEL_HOST" &&
    env_set "$file" REMNAWAVE_TOKEN "$PANEL_TOKEN" &&
    env_set "$file" REMNAWAVE_COOKIE "$PANEL_COOKIE" &&
    env_set "$file" REMNAWAVE_WEBHOOK_SECRET "$PANEL_SECRET"
}
wait_http() {
    local url=$1 attempt
    for ((attempt=0;attempt<45;attempt++)); do
        if curl -fsS --max-time 3 -o /dev/null -- "$url" 2>/dev/null; then return; fi
        sleep 3
    done
    say "Сервис не ответил: $url" >&2
    return 1
}
create_cabinet_files() {
    local domain=$1 secret=$2 directory
    directory=$(cabinet_dir)
    mkdir -p -- "$directory"
    install -m 600 "$ROOT/templates/cabinet.yml" "$directory/docker-compose.yml"
    env_set "$directory/.env" API_URL http://remnashop:5000
    env_set "$directory/.env" CABINET_PROXY_SECRET "$secret"
    env_set "$SHOP/.env" CABINET_DOMAIN "$domain"
    env_set "$SHOP/.env" CABINET_PROXY_SECRET "$secret"
}
install_stack() {
    local shop_domain cabinet_domain secret service target stage
    if shop_exists; then
        show_installation
        if cabinet_exists; then
            say 'Используйте пункты обслуживания для найденных проектов.'
        else
            need_shop
            need_docker
            add_cabinet
        fi
        return
    fi
    if cabinet_exists; then die 'Обнаружен отдельный кабинет. Проверьте проект Compose магазина перед установкой.'; fi
    [[ ! -e $SHOP ]] || die "Каталог $SHOP уже существует. Проверьте конфигурацию."
    for service in remnashop remnashop-db remnashop-redis remnashop-telegram remnashop-cabinet; do
        if docker container inspect "$service" >/dev/null 2>&1; then
            die "Контейнер $service уже существует. Проверьте проект Compose."
        fi
    done
    for service in remnashop-db-data remnashop-redis-data remnashop-media-data; do
        if docker volume inspect "$service" >/dev/null 2>&1; then
            die "Том $service уже существует. Восстановите соответствующий .env перед запуском."
        fi
    done
    shop_domain=$(read_domain 'Домен магазина')
    cabinet_domain=$(read_domain 'Домен кабинета')
    [[ $shop_domain != "$cabinet_domain" ]] || die 'Для кабинета нужен отдельный домен.'
    read_panel
    target=$SHOP
    stage=$(mktemp -d "$target.stage.XXXXXX")
    (
        trap 'if [[ -d $stage ]]; then rm -rf -- "$stage"; fi' EXIT
        SHOP=$stage
        CABINET_DIR="$stage/cabinet"
        install -m 600 "$ROOT/templates/shop.yml" "$SHOP/docker-compose.yml"
        env_set "$SHOP/.env" APP_DOMAIN "$shop_domain"
        env_set "$SHOP/.env" APP_CRYPT_KEY "$(openssl rand -base64 32)"
        env_set "$SHOP/.env" APP_JWT_SECRET "$(openssl rand -hex 48)"
        env_set "$SHOP/.env" DATABASE_PASSWORD "$(openssl rand -hex 32)"
        env_set "$SHOP/.env" REDIS_PASSWORD "$(openssl rand -hex 32)"
        write_panel "$SHOP/.env"
        secret=$(openssl rand -hex 32)
        create_cabinet_files "$cabinet_domain" "$secret"
        shop config -q
        cabinet config -q
        mv -T -- "$stage" "$target"
    )
    CABINET_DIR="$SHOP/cabinet"
    start_services
    register_version "$ROOT" "$VERSION"
    setup_proxy
    show_webhook_hint
}
start_services() {
    if ! docker network inspect "$NETWORK" >/dev/null 2>&1; then docker network create "$NETWORK" >/dev/null; fi
    shop config -q
    if cabinet_exists; then cabinet config -q; fi
    shop_services up -d
    wait_http http://127.0.0.1:5000/readyz
    if cabinet_exists; then
        cabinet up -d --no-deps remnashop-cabinet
        wait_http http://127.0.0.1:5010/
    fi
}
add_cabinet() {
    local domain secret existing directory conflict
    if cabinet_exists; then
        show_installation
        say 'Используйте пункты обслуживания для найденных проектов.'
        return
    fi
    directory=$(cabinet_dir)
    for conflict in .env compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
        [[ ! -e $directory/$conflict ]] || die "Файл $directory/$conflict уже существует. Проверьте его назначение."
    done
    existing=$(env_get "$SHOP/.env" CABINET_DOMAIN)
    secret=$(env_get "$SHOP/.env" CABINET_PROXY_SECRET)
    if [[ -n $existing ]]; then
        valid_domain "$existing" || die 'Существующий CABINET_DOMAIN некорректен.'
        domain=$existing
    else
        domain=$(read_domain 'Домен кабинета')
    fi
    [[ $domain != "$(env_get "$SHOP/.env" APP_DOMAIN)" ]] || die 'Для кабинета нужен отдельный домен.'
    [[ -n $secret ]] || secret=$(openssl rand -hex 32)
    cp -p -- "$SHOP/.env" "$(mktemp "$DATA/pre-cabinet.env.XXXXXX")"
    create_cabinet_files "$domain" "$secret"
    start_services
    register_version "$ROOT" "$VERSION"
    setup_proxy
}
reconfigure_panel() {
    local old backup candidate
    old=$(env_get "$SHOP/.env" REMNAWAVE_HOST)
    read_panel
    say "Панель: $old → $PANEL_HOST."
    say 'Если меняется сама панель, заранее сверьте UUID пользователей и групп в тарифах.'
    confirm 'Применить параметры?' || return 0
    backup=$(mktemp "$DATA/pre-panel.env.XXXXXX")
    cp -p -- "$SHOP/.env" "$backup"
    candidate=$(mktemp "$SHOP/.env.pending.XXXXXX")
    cp -p -- "$SHOP/.env" "$candidate"
    write_panel "$candidate"
    mv -f -- "$candidate" "$SHOP/.env"
    if shop config -q && shop_services up -d --pull never && wait_http http://127.0.0.1:5000/readyz; then
        show_webhook_hint
    else
        cp -p -- "$backup" "$SHOP/.env"
        shop_services up -d --pull never
        die 'Настройки подключения восстановлены из копии.'
    fi
}
show_webhook_hint() {
    say "В Remnawave добавьте https://$(env_get "$SHOP/.env" APP_DOMAIN)/api/v1/remnawave в WEBHOOK_URL и включите WEBHOOK_ENABLED=true."
    say 'Сохраните другие URL через запятую. В Remnashop настройте токен Telegram-бота через панель.'
    say 'Первый вход: remnashop-installer --owner. Mini App: укажите домен кабинета через BotFather.'
}
setup_owner() {
    local login pass again runner
    tui_read 'Логин владельца: ' login
    tui_read -s 'Пароль владельца (от 24 символов, A–Z, a–z и цифра): ' pass; printf '\n'
    tui_read -s 'Повторите пароль: ' again; printf '\n'
    [[ $pass == "$again" ]] || die 'Пароли не совпадают.'
    valid_owner_password "$pass" || die 'Требуется не менее 24 символов, включая A–Z, a–z и цифру.'
    runner=$(cat <<'PY'
import json
import sys
import urllib.error
import urllib.request

login, password = (sys.stdin.readline().rstrip("\n") for _ in range(2))
req = urllib.request.Request(
    "http://127.0.0.1:5000/api/v1/auth/bootstrap",
    json.dumps({"login": login, "password": password}).encode(),
    {"Content-Type": "application/json", "X-Forwarded-Proto": "https"},
)
try:
    with urllib.request.urlopen(req, timeout=15) as result:
        if result.status != 201:
            sys.exit("Неожиданный ответ API.")
except urllib.error.HTTPError as error:
    sys.exit(f"Создание владельца: HTTP {error.code}. 409 — владелец уже создан, 422 — проверьте логин и пароль.")
print("Владелец создан. Откройте домен магазина и войдите в панель.")
PY
)
    printf '%s\n' "$login" "$pass" | python3 -c "$runner"
}
valid_owner_password() {
    [[ ${#1} -ge 24 && $1 =~ [A-Z] && $1 =~ [a-z] && $1 =~ [0-9] ]]
}
telegram_status() {
    local runner
    runner=$(cat <<'PY'
import asyncio
import sys
from app.core.config import AppConfig
from app.core.security.crypt import decrypt_value
from app.modules.settings.telegram_status import fetch_bot_status

line = sys.stdin.readline().rstrip("\n")
if not line:
    sys.exit("Telegram: токен пока не настроен.")
token, proxy = line.split("|", 1)
config = AppConfig.get()
key = config.crypt_key.get_secret_value()
status = asyncio.run(fetch_bot_status(decrypt_value(token, key), decrypt_value(proxy, key) if proxy else None))
target = "https://" + config.domain.get_secret_value() + "/api/v1/telegram"
ready = status.webhook_url == target and not status.error
print("Telegram webhook: " + ("OK" if ready else "не подтверждён"))
print("Telegram pending updates:", status.pending_update_count)
if not ready:
    sys.exit(1)
PY
)
    shop exec -T remnashop-db sh -c 'psql -v ON_ERROR_STOP=1 -At -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select token, coalesce(proxy_url, \$\$\$\$) from bot_settings where token is not null limit 1"' |
        shop exec -T remnashop-telegram python -c "$runner"
}
check_stack() {
    local -a opts=()
    if [[ ${RS_CONSOLE:-} == 1 ]]; then opts=(--format '{{printf "%-26s" .Service}} {{.Status}}'); fi
    shop_services ps "${opts[@]}"
    if cabinet_exists; then cabinet ps "${opts[@]}" remnashop-cabinet; fi
    verify_proxy
    if ! telegram_status; then
        say 'Проверьте токен бота и маршрутизацию /api/v1/telegram.'
        return 1
    fi
}
restart_stack() {
    confirm 'Перезапустить контейнеры проекта Remnashop?' || return 0
    shop_services restart
    if cabinet_exists; then cabinet restart remnashop-cabinet; fi
    wait_http http://127.0.0.1:5000/readyz
}
component_image() {
    case $1 in
        shop) say ghcr.io/remnashop/remnashop ;;
        cabinet) say ghcr.io/remnashop/remnashop-cabinet ;;
        page) say "$PAGE_REPO" ;;
    esac
}
component_build_version() {
    local version
    local shop_version='^__version__[[:blank:]]*=[[:blank:]]*"([0-9]+\.[0-9]+\.[0-9]+)"$'
    case $1 in
        shop)
            version=$(timeout 3 docker exec remnashop cat /opt/remnashop/app/__version__.py 2>/dev/null) || return
            [[ $version =~ $shop_version ]] || return 1
            version=${BASH_REMATCH[1]}
            ;;
        cabinet)
            version=$(timeout 3 docker exec remnashop-cabinet printenv CABINET_BUILD_TAG 2>/dev/null) || return
            ;;
        *) return 1 ;;
    esac
    version=v${version#v}
    component_tag "$version" && say "$version"
}
component_local() {
    local component=$1 container=remnashop ref digest repository tag arch='-' os='-'
    if [[ $component == cabinet ]]; then container=remnashop-cabinet; fi
    if [[ $component == page ]]; then container=$PAGE_SERVICE; fi
    if ! read -r ref digest < <(timeout 3 docker inspect --type container --format '{{.Config.Image}} {{.Image}}' "$container" 2>/dev/null); then
        say '- - - -'
        return
    fi
    if [[ $component == page ]] && ! page_frontend_visible; then say '~ - - -'; return; fi
    repository=$(component_image "$component")
    case $ref in
        "$repository") tag='?' ;;
        "$repository":*) tag=${ref#"$repository:"}; component_tag "$tag" || tag='?' ;;
        "$repository"@sha256:*) tag='?' ;;
        *) say '~ - - -'; return ;;
    esac
    if [[ $component == page && $tag == '?' ]]; then tag=$(page_cached_version "$digest") || tag='?'; fi
    if [[ $tag == '?' ]]; then tag=$(component_build_version "$component") || tag='?'; fi
    if [[ $tag == '?' && $digest =~ ^sha256:[a-f0-9]{64}$ ]]; then
        read -r arch os < <(timeout 3 docker image inspect --format '{{.Architecture}} {{.Os}}' "$digest" 2>/dev/null) || true
    fi
    printf '%s %s %s %s\n' "$tag" "${digest:--}" "${arch:--}" "${os:--}"
}
component_status() {
    local tag digest arch os result installed latest
    read -r tag digest arch os < <(component_local "$1")
    case $tag in
        -|'~') printf '%s -\n' "$tag" ;;
        *)
            if result=$(component_remote "$1" "$tag" "$digest" "$arch" "$os") &&
               read -r installed latest <<< "$result" && component_tag "$latest" &&
               { component_tag "$installed" || [[ $installed == '?' ]]; }; then
                if [[ $1 == page && $tag == '?' ]] && component_tag "$installed"; then
                    page_cache_version "$digest" "$installed" || true
                fi
                printf '%s %s\n' "$installed" "$latest"
            else
                printf '%s !\n' "$tag"
            fi ;;

    esac
}
component_newer() {
    component_tag "$1" && component_tag "$2" && version_newer "${2#v}" "${1#v}"
}
component_compatible() {
    component_tag "$1" && component_tag "$2" && [[ ${1%.*} == "${2%.*}" ]]
}

prepare_component_images() {
    local component=$1 tag=$2 directory=$3 stage=$4 config repository
    local compose=shop
    if [[ $component == cabinet ]]; then compose=cabinet; fi
    repository=$(component_image "$component")
    config=$("$compose" --profile '*' config --format json) || return
    python3 -c '
import json
import re
import sys

component, repo, tag, header = sys.argv[1:]
services = json.load(sys.stdin)["services"]
units = ("remnashop-cabinet",) if component == "cabinet" else (
    "remnashop", "remnashop-telegram", "remnashop-worker",
    "remnashop-scheduler", "remnashop-admin-api",
)
if units[0] not in services:
    sys.exit("Обязательный сервис отсутствует в Compose.")
print(header)
print("services:")
for unit in units:
    if unit not in services:
        continue
    reference = services[unit].get("image", "")
    suffix = "-telegram" if unit == "remnashop-telegram" else ""
    allowed = rf"{re.escape(repo)}:(?:latest|v[0-9]+\.[0-9]+\.[0-9]+){suffix}"
    if services[unit].get("build") or not re.fullmatch(allowed, reference):
        sys.exit(f"{unit}: Compose использует нестандартный образ. Проверьте конфигурацию.")
    print(f"  {unit}:\n    image: {repo}:{tag}{suffix}")
' "$component" "$repository" "$tag" "$MANAGED_IMAGE_HEADER" <<< "$config" > "$stage" || return
    local services
    local -a running=()
    services=$("$compose" ps --status running --services) || return
    mapfile -t running <<< "$services"
    COMPONENT_SERVICES=()
    local service
    for service in "${running[@]}"; do
        if [[ $service =~ ^[a-z0-9-]+$ ]] && grep -Fxq -- "  $service:" "$stage"; then
            COMPONENT_SERVICES+=("$service")
        fi
    done
    if [[ $component == shop ]]; then service=remnashop; else service=remnashop-cabinet; fi
    printf '%s\n' "${COMPONENT_SERVICES[@]}" | grep -Fxq -- "$service" ||
        die "В $directory должен работать сервис $service."
}

apply_component_updates() (
    local shop_tag=$1 cabinet_tag=$2 shop_stage='' cabinet_stage='' directory shop_file cabinet_file available docker_root
    local -a shop_units=() cabinet_units=() workers=()
    trap 'rm -f -- "${shop_stage:-}" "${cabinet_stage:-}"' EXIT
    docker_root=$(docker info --format '{{.DockerRootDir}}')
    available=$(df -Pm "$docker_root" | awk 'END{print $4}')
    [[ $available =~ ^[0-9]+$ ]] && ((available >= 1024)) ||
        die 'Для загрузки образов освободите хотя бы 1 ГиБ на разделе Docker.'
    shop_file="$SHOP/.remnashop-installer-shop-images.yml"
    directory=$(cabinet_dir)
    cabinet_file="$directory/.remnashop-installer-cabinet-images.yml"
    if [[ -n $shop_tag ]]; then
        guard_image_override "$shop_file"
        shop_stage=$(mktemp "$SHOP/.remnashop-images.XXXXXX")
        prepare_component_images shop "$shop_tag" "$SHOP" "$shop_stage"
        shop_units=("${COMPONENT_SERVICES[@]}")
        local service
        for service in "${shop_units[@]}"; do
            if [[ $service != remnashop ]]; then workers+=("$service"); fi
        done
        COMPOSE_EXTRA_IMAGE_FILE=$shop_stage shop config -q
    fi
    if [[ -n $cabinet_tag ]]; then
        guard_image_override "$cabinet_file"
        cabinet_stage=$(mktemp "$directory/.remnashop-images.XXXXXX")
        prepare_component_images cabinet "$cabinet_tag" "$directory" "$cabinet_stage"
        cabinet_units=("${COMPONENT_SERVICES[@]}")
        COMPOSE_EXTRA_IMAGE_FILE=$cabinet_stage cabinet config -q
    fi
    backup_stack
    if [[ -n $shop_stage ]]; then COMPOSE_EXTRA_IMAGE_FILE=$shop_stage shop pull "${shop_units[@]}"; fi
    if [[ -n $cabinet_stage ]]; then COMPOSE_EXTRA_IMAGE_FILE=$cabinet_stage cabinet pull "${cabinet_units[@]}"; fi
    if [[ -n $shop_stage ]]; then
        mv -fT -- "$shop_stage" "$shop_file"
        if (("${#workers[@]}")); then shop stop "${workers[@]}"; fi
        if ! shop up -d --no-deps --wait --wait-timeout 480 remnashop; then
            die 'API не стало готово. Кабинет ещё не обновлён. Проверьте логи и резервную копию перед восстановлением.'
        fi
        if (("${#workers[@]}")); then shop up -d --no-deps --wait --wait-timeout 180 "${workers[@]}"; fi
        say "Remnashop обновлён до $shop_tag."
    fi
    if [[ -n $cabinet_stage ]]; then
        mv -fT -- "$cabinet_stage" "$cabinet_file"
        cabinet up -d --no-deps --wait --wait-timeout 120 "${cabinet_units[@]}"
        local attempt
        for attempt in {1..15}; do
            if cabinet exec -T remnashop-cabinet wget -q -O /dev/null http://127.0.0.1/; then break; fi
            sleep 2
        done
        if ((attempt == 15)); then
            cabinet exec -T remnashop-cabinet wget -q -O /dev/null http://127.0.0.1/ ||
                die 'Кабинет запущен, но HTTP-проверка не прошла. Проверьте логи и резервную копию.'
        fi
        say "Кабинет обновлён до $cabinet_tag."
    fi
)
guard_image_override() {
    if [[ -e $1 || -L $1 ]]; then
        [[ -f $1 && ! -L $1 ]] && grep -Fxq -- "$MANAGED_IMAGE_HEADER" "$1" ||
            die "Файл $1 уже занят. Проверьте файлы Compose."
    fi
}

update_components() {
    local shop_current shop_latest cabinet_current cabinet_latest choice shop_target='' cabinet_target=''
    local page_current page_latest page_target=''
    say 'Проверяем стабильные релизы Remnashop, кабинета и страницы подписки…'
    read -r shop_current shop_latest < <(component_status shop)
    read -r cabinet_current cabinet_latest < <(component_status cabinet)
    read -r page_current page_latest < <(component_status page)
    say "Remnashop   $(component_version_text "$shop_current" "$shop_latest")"
    say "Кабинет     $(component_version_text "$cabinet_current" "$cabinet_latest")"
    say "Подписка    $(component_version_text "$page_current" "$page_latest")"
    if component_newer "$shop_current" "$shop_latest" && [[ $shop_current == v1.* && $shop_latest == v1.* ]]; then
        if [[ $cabinet_current == '-' ]] && ! cabinet_exists; then
            shop_target=$shop_latest
        elif component_compatible "$shop_latest" "$cabinet_current"; then
            shop_target=$shop_latest
        elif component_newer "$cabinet_current" "$cabinet_latest" &&
            component_compatible "$shop_latest" "$cabinet_latest"; then
            shop_target=$shop_latest
            cabinet_target=$cabinet_latest
        fi
    fi
    if [[ -n $shop_target ]]; then
        if [[ -n $cabinet_target ]]; then
            say "1. Обновить Remnashop до $shop_target, затем кабинет до $cabinet_target"
        else
            say "1. Обновить Remnashop до $shop_target"
        fi
    fi
    local cabinet_only=''
    if component_newer "$cabinet_current" "$cabinet_latest" &&
        component_compatible "$shop_current" "$cabinet_latest"; then
        cabinet_only=$cabinet_latest
        say "2. Обновить кабинет до $cabinet_only"
    fi
    if component_newer "$page_current" "$page_latest" && [[ $page_latest == v1.* ]]; then
        page_target=$page_latest
        say "3. Обновить страницу подписки до $page_target"
    fi
    if [[ -z $shop_target && -z $cabinet_only && -z $page_target ]]; then
        say 'Совместимого обновления для установки из меню нет.'
        say 'Версии и требования: https://remnashop.dev/docs/getting-started/requirements/'
        return
    fi
    say '0. Назад'
    tui_read 'Выберите действие: ' choice || return 0
    case $choice in
        1) [[ -n $shop_target ]] || die 'Этот вариант недоступен.' ;;
        2) [[ -n $cabinet_only ]] || die 'Этот вариант недоступен.'; shop_target=''; cabinet_target=$cabinet_only ;;
        3) [[ -n $page_target ]] || die 'Этот вариант недоступен.'
           page_update "$page_current" "$page_target"; return ;;
        0|'') return 0 ;;
        *) die 'Неизвестный вариант.' ;;
    esac
    say 'Примечания к релизам: https://remnashop.dev/docs/overview/whats-new/'
    confirm 'Создать резервную копию и применить обновление? Сервисы могут быть временно недоступны.' || return 0
    need_shop
    apply_component_updates "$shop_target" "$cabinet_target"
}

snapshot_project() {
    local target=$1 directory=$2 file index=0 copy
    shift 2
    mkdir -- "$target"
    if [[ -f $directory/.env ]]; then cp -p -- "$directory/.env" "$target/.env"; fi
    printf 'project_directory\t%s\n' "$directory" > "$target/paths.tsv"
    for file in "$@"; do
        ((index+=1))
        copy="$index-${file##*/}"
        cp -p -- "$file" "$target/$copy"
        printf '%s\t%s\n' "$copy" "$file" >> "$target/paths.tsv"
    done
}
backup_config() {
    local out=$1 file directory
    local -a shop_files=("${SHOP_FILES[@]}") cabinet_files=("${CABINET_FILES[@]}")
    if ((${#shop_files[@]} == 0)); then
        file=$(compose_file "$SHOP" remnashop)
        mapfile -t shop_files < <(compose_files "$file")
    fi
    append_managed_compose_files "$SHOP" shop shop_files
    mkdir -- "$out/config"
    snapshot_project "$out/config/shop" "$SHOP" "${shop_files[@]}"
    if cabinet_exists; then
        directory=$(cabinet_dir)
        if ((${#cabinet_files[@]} == 0)); then
            file=$(compose_file "$directory" remnashop-cabinet)
            mapfile -t cabinet_files < <(compose_files "$file")
        fi
        append_managed_compose_files "$directory" cabinet cabinet_files
        snapshot_project "$out/config/cabinet" "$directory" "${cabinet_files[@]}"
    fi
    tar -C "$out/config" -czf "$out/config.tar.gz" .
    rm -rf -- "$out/config"
}
backup_stack() {
    local out
    mkdir -p -- "$DATA/backups"
    out=$(mktemp -d "$DATA/backups/$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
    trap 'say "Копия не завершена: $out" >&2' ERR
    backup_config "$out"
    shop exec -T remnashop-db sh -c 'exec pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > "$out/database.dump"
    shop exec -T remnashop-db pg_restore -l < "$out/database.dump" >/dev/null
    shop exec -T remnashop tar --exclude=./backups -C /opt/remnashop/media -cf - . | gzip > "$out/media.tar.gz"
    (cd -- "$out" && sha256sum config.tar.gz database.dump media.tar.gz > SHA256SUMS)
    trap - ERR
    say "Копия создана: $out"
}

# Subscription page. Keep the implementation inside the original release file
# set so older installers can unpack this release via their strict allowlist.
page_frontend_visible() {
    local mounts path
    mounts=$(timeout 4 docker inspect --type container --format '{{range .Mounts}}{{println .Destination}}{{end}}' "$PAGE_SERVICE" 2>/dev/null) || return 1
    while IFS= read -r path; do
        case $path in
            /opt/app/frontend/assets/remnashop.json) ;;
            /opt|/opt/app|/opt/app/frontend|/opt/app/frontend/*) return 1 ;;
        esac
    done <<< "$mounts"
}
page_cached_version() {
    local digest tag
    [[ -f $DATA/page.version && ! -L $DATA/page.version ]] || return 1
    read -r digest tag < "$DATA/page.version" || return 1
    [[ $digest == "$1" && $digest =~ ^sha256:[a-f0-9]{64}$ ]] && component_tag "$tag" && say "$tag"
}
page_cache_version() {
    local tmp
    [[ -d $DATA && $1 =~ ^sha256:[a-f0-9]{64}$ ]] && component_tag "$2" || return 1
    tmp=$(mktemp "$DATA/.page-version.XXXXXX") || return
    printf '%s %s\n' "$1" "$2" > "$tmp" && mv -fT -- "$tmp" "$DATA/page.version"
}
page_find() {
    local directory file
    PAGE_DIR=''
    PAGE_PROJECT=''
    PAGE_FILES=()
    if compose_labels "$PAGE_SERVICE"; then
        PAGE_DIR=$FOUND_DIR
        PAGE_PROJECT=$FOUND_PROJECT
        PAGE_FILES=("${FOUND_FILES[@]}")
        return
    fi
    for directory in "$PAGE_HOME" "${PAGE_HOME%/*}"; do
        if file=$(compose_file "$directory" "$PAGE_SERVICE"); then
            PAGE_DIR=$directory
            mapfile -t PAGE_FILES < <(compose_files "$file")
            return
        fi
    done
    return 1
}
page_compose() {
    local path
    local -a flags=(--project-directory "$PAGE_DIR")
    [[ -z $PAGE_PROJECT ]] || flags+=(-p "$PAGE_PROJECT")
    for path in "${PAGE_FILES[@]}"; do flags+=(-f "$path"); done
    COMPOSE_REMOVE_ORPHANS=0 docker compose "${flags[@]}" "$@"
}
page_verify() {
    local state
    state=$(docker inspect --type container --format '{{.Image}} {{.State.Running}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$PAGE_SERVICE") || return
    [[ $state == "$1 true healthy" ]] && page_frontend_visible
}
page_start() {
    page_compose up -d --no-deps --pull never --wait --wait-timeout 150 "$PAGE_SERVICE" && page_verify "$1"
}
page_backup() {
    local dir file idx=0
    mkdir -p "$DATA/backups"
    dir=$(mktemp -d "$DATA/backups/subpage-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX") || return
    for file in "${PAGE_FILES[@]}" "$PAGE_DIR/.env" "$PAGE_DIR/remnashop.json" "${2:-}"; do
        [[ -f $file ]] || continue
        idx=$((idx + 1))
        cp -L -- "$file" "$dir/$idx-${file##*/}" || return
        printf '%s %s\n' "$idx" "$file" >> "$dir/paths" || return
    done
    PAGE_ROLLBACK="local/remnashop-page-rollback:${dir##*/}"
    docker image tag "$1" "$PAGE_ROLLBACK" || return
    printf '%s\n' "$1" "$PAGE_ROLLBACK" > "$dir/image"
    say "Резервная копия: $dir"
}
page_config() {
    page_compose config --format json | python3 -c '
import json, os, sys
service, ref = sys.argv[1:]
cfg = json.load(sys.stdin)["services"][service]
if cfg.get("build") or cfg.get("image") != ref or cfg.get("container_name") != service:
    sys.exit("Образ или имя контейнера отличается от конфигурации Compose.")
for mount in cfg.get("volumes", []):
    path = mount.get("target", "").rstrip("/")
    if path == "/opt/app/frontend/assets/remnashop.json":
        src = mount.get("source", "")
        if mount.get("type") != "bind" or not os.path.isfile(src) or "\n" in src:
            sys.exit("Не найден файл remnashop.json.")
        print(src)
    elif path in ("/opt", "/opt/app", "/opt/app/frontend") or path.startswith("/opt/app/frontend/"):
        sys.exit("Внешний интерфейс перекрывает образ. Проверьте volumes.")
' "$PAGE_SERVICE" "$1"
}
page_update() (
    local current=$1 target=$2 old ref id conf overlay next backup='' old_cid config_id
    component_newer "$current" "$target" && [[ $target == v1.* ]] || die 'Совместимого обновления нет.'
    page_find && [[ -n $PAGE_PROJECT ]] || die 'Не удалось определить исходный проект Compose.'
    read -r old_cid old ref < <(docker inspect --type container --format '{{.Id}} {{.Image}} {{.Config.Image}}' "$PAGE_SERVICE")
    [[ $ref == "$PAGE_REPO:latest" || $ref == "$PAGE_REPO" || $ref == "$PAGE_REPO:$current" ]] ||
        die 'Нестандартный или изменившийся тег. Обновление отменено.'
    page_verify "$old" || die 'Для обновления нужна исправная страница со встроенным интерфейсом.'
    config_id=$(page_compose ps -q "$PAGE_SERVICE")
    [[ $config_id == "$old_cid" ]] || die 'Проверьте проект Compose.'
    conf=$(page_config "$ref") || return
    overlay="$PAGE_DIR/.remnashop-installer-page-images.yml"
    guard_image_override "$overlay"
    if [[ -e $overlay && " ${PAGE_FILES[*]} " != *" $overlay "* ]]; then die "Найден неактивный файл $overlay. Проверьте проект."; fi
    say "Страница подписки $current → $target · $PAGE_DIR"
    say 'Проверьте совместимость кабинета: https://remnashop.dev/docs/getting-started/subscription-page/'
    confirm 'Сохранить копию и обновить только страницу подписки?' || return 0
    page_backup "$old" "$conf" || return
    docker pull "$PAGE_REPO:$target" || return
    id=$(docker image inspect --format '{{.Id}}' "$PAGE_REPO:$target")
    [[ $id =~ ^sha256:[a-f0-9]{64}$ && $id != "$old" ]] || die 'Проверьте идентификатор нового образа.'
    [[ $(docker inspect --type container --format '{{.Id}}' "$PAGE_SERVICE") == "$old_cid" ]] ||
        die 'Контейнер изменился. Вернитесь в меню.'
    if [[ $ref == "$PAGE_REPO:$current" ]]; then
        # A pinned project needs a persistent Compose override. Keep the
        # original file order for rollback and never edit the panel YAML.
        local -a original_files=("${PAGE_FILES[@]}")
        if [[ -f $overlay ]]; then
            backup=$(mktemp "$PAGE_DIR/.page-saved.XXXXXX")
            cp -- "$overlay" "$backup"
        fi
        next=$(mktemp "$PAGE_DIR/.page-image.XXXXXX")
        printf '%s\nservices:\n  %s:\n    image: %s\n' "$MANAGED_IMAGE_HEADER" "$PAGE_SERVICE" "$PAGE_REPO:$target" > "$next"
        local known found=''
        for known in "${PAGE_FILES[@]}"; do if [[ $known == "$overlay" ]]; then found=yes; fi; done
        [[ $found == yes ]] || PAGE_FILES+=("$overlay")
        mv -fT -- "$next" "$overlay"
    else
        # Keep :latest working with plain docker compose in a shared project.
        docker image tag "$id" "$PAGE_REPO:latest" || return
    fi
    if ! page_start "$id"; then
        say 'Не прошла проверка готовности. Возвращаем прежнюю страницу.'
        if [[ $ref == "$PAGE_REPO:$current" ]]; then
            if [[ -n $backup ]]; then mv -fT -- "$backup" "$overlay"; else rm -f -- "$overlay"; fi
            PAGE_FILES=("${original_files[@]}")
        fi
        docker image tag "$old" "$ref"
        page_start "$old" || die "Откат не завершён. Старый образ: $PAGE_ROLLBACK."
        die 'Обновление отменено, предыдущая версия восстановлена.'
    fi
    if [[ -n $backup ]]; then rm -f -- "$backup"; fi
    page_cache_version "$id" "$target" || true
    say "Страница подписки обновлена до $target."
)

page_install() (
    local target=$1 domain web panel token id method
    component_tag "$target" && [[ $target == v1.* ]] || die 'Не удалось выбрать стабильный релиз 1.x.'
    if page_find || docker container inspect "$PAGE_SERVICE" >/dev/null 2>&1 ||
        [[ -e $PAGE_HOME || -L $PAGE_HOME ]]; then
        die 'Проект, каталог или контейнер страницы уже существует. Повторная установка запрещена.'
    fi
    domain=$(read_domain 'Отдельный домен страницы подписки')
    tui_read 'Домен кабинета без https:// (Enter — без кабинета): ' web
    [[ -z $web ]] || { valid_domain "$web" && [[ ${web,,} != "$domain" ]]; } || die 'Проверьте домен кабинета.'
    tui_read 'Панель Remnawave: [1] HTTPS-домен, [2] локальная Docker-сеть (1): ' method
    case ${method:-1} in
        1)
            panel=$(read_domain 'Домен Remnawave')
            [[ $panel != "$domain" && $panel != "${web,,}" ]] || die 'Для панели нужен другой домен.'
            panel=https://$panel ;;
        2)
            docker network inspect "$NETWORK" >/dev/null || die "Не найдена сеть $NETWORK."
            panel=http://remnawave:3000 ;;
        *) die 'Неизвестный способ подключения.' ;;
    esac
    say "Страница $target · https://$domain → 127.0.0.1:3010 · $panel"
    say 'Потребуется прокси HTTPS. Настройки панели и действующего прокси не изменятся.'
    confirm "Создать отдельный проект $PAGE_HOME?" || return 0
    tui_read -s 'API-токен Remnawave для страницы подписки: ' token
    printf '\n'
    [[ $token =~ ^[a-zA-Z0-9._~+%=/:-]{16,2048}$ ]] || die 'Недопустимый формат токена.'
    docker pull "$PAGE_REPO:$target" || return
    id=$(docker image inspect --format '{{.Id}}' "$PAGE_REPO:$target")
    [[ $id =~ ^sha256:[a-f0-9]{64}$ ]] || die 'Не удалось проверить образ.'
    mkdir -p -- "${PAGE_HOME%/*}"
    mkdir -m 700 -- "$PAGE_HOME" || return
    PAGE_DIR=$PAGE_HOME
    PAGE_PROJECT=remnashop-subpage
    PAGE_FILES=("$PAGE_HOME/docker-compose.yml")
    printf 'APP_PORT=3010\nREMNAWAVE_PANEL_URL=%s\nREMNAWAVE_API_TOKEN=%s\n' "$panel" "$token" > "$PAGE_HOME/.env"
    unset token
    if [[ -n $web ]]; then printf '{"cabinetUrl":"https://%s"}\n' "${web,,}"; else printf '{}\n'; fi > "$PAGE_HOME/remnashop.json"
    chmod 644 "$PAGE_HOME/remnashop.json"
    cat > "${PAGE_FILES[0]}" <<YAML
name: $PAGE_PROJECT
services:
  $PAGE_SERVICE:
    image: $PAGE_REPO:$target
    container_name: $PAGE_SERVICE
    hostname: $PAGE_SERVICE
    restart: unless-stopped
    env_file: [.env]
    ports:
      - "127.0.0.1:3010:3010"
    volumes:
      - ./remnashop.json:/opt/app/frontend/assets/remnashop.json:ro
YAML
    if [[ $panel == http://remnawave:3000 ]]; then
        printf '    networks: [%s]\nnetworks:\n  %s:\n    external: true\n' "$NETWORK" "$NETWORK" >> "${PAGE_FILES[0]}"
    fi
    page_compose config -q
    if ! page_start "$id"; then
        die "Страница не запустилась. Проверьте порт, панель и .env в $PAGE_HOME, затем выполните docker compose up -d в этом каталоге."
    fi
    page_cache_version "$id" "$target" || true
    say "Контейнер $target готов. Направьте https://$domain/ на http://127.0.0.1:3010, включая /assets/."
    say "В настройках Remnawave укажите SUB_PUBLIC_DOMAIN=$domain."
    if [[ -n $web ]]; then
        say "Добавьте https://$domain в APP_ORIGINS магазина через запятую, сохранив прежние адреса. Пересоздайте API магазина."
        say 'Для перехода к продлению из версии 1.1.1 нужен кабинет 1.3.1 или новее.'
    fi
    say 'Откройте полную ссылку тестовой подписки в браузере.'
)
subscription_menu() {
    local installed latest choice
    read -r installed latest < <(component_status page)
    case $installed in
        -)
            if page_find; then die "Найден Compose в $PAGE_DIR. Проверьте запуск имеющегося сервиса."; fi
            read -r _ latest < <(component_remote page - - - -) || die 'Не удалось получить релиз страницы с GitHub.'
            page_install "$latest"
            return ;;
        '~') die 'Другой образ или внешний интерфейс. Автоматическая замена отключена. https://remnashop.dev/docs/getting-started/subscription-page/' ;;
    esac
    say "Страница подписки · $(component_version_text "$installed" "$latest")"
    page_find || die 'Не удалось определить файлы Compose.'
    say "Проект: $PAGE_DIR"
    if component_newer "$installed" "$latest" && [[ $latest == v1.* ]]; then say "1. Обновить до $latest"; fi
    say '2. Перезапустить страницу после изменения инструкций'
    say '0. Назад'
    tui_read 'Выберите действие: ' choice || return 0
    case $choice in
        1) page_update "$installed" "$latest" ;;
        2)
            compose_labels "$PAGE_SERVICE" || die 'Не удалось подтвердить проект.'
            confirm 'Перезапустить только страницу подписки?' || return 0
            page_compose restart --no-deps "$PAGE_SERVICE" ;;
        0|'') return 0 ;;
        *) die 'Неизвестный вариант.' ;;
    esac
}
