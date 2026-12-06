#!/usr/bin/env bash

APP_IMAGE=ghcr.io/remnashop/remnashop:v1.1.0
shop() { docker compose --project-directory "$SHOP" -f "$SHOP/docker-compose.yml" "$@"; }
cabinet() { docker compose --project-directory "$SHOP/cabinet" -f "$SHOP/cabinet/docker-compose.yml" "$@"; }
cabinet_exists() { [[ -f $SHOP/cabinet/docker-compose.yml ]]; }
read_panel() {
    local method release
    read -rp 'Remnawave: [1] HTTPS-домен, [2] локальная Docker-сеть (1): ' method
    PANEL_COOKIE=''
    case ${method:-1} in
        1)
            PANEL_HOST=$(read_domain 'Домен панели (без https://)')
            read -rsp 'Cookie eGames key=value (Enter, если не используется): ' PANEL_COOKIE
            printf '\n'
            [[ -z $PANEL_COOKIE || $PANEL_COOKIE =~ ^[a-zA-Z0-9._-]+=[a-zA-Z0-9._~+%=/:-]+$ ]] || die 'Cookie должна быть в формате key=value.'
            ;;
        2)
            PANEL_HOST=remnawave
            docker network inspect "$NETWORK" >/dev/null 2>&1 || die "Сеть $NETWORK ещё не создана панелью."
            ;;
        *) die 'Неизвестный способ подключения.' ;;
    esac
    read -rp 'Версия Remnawave (как указано в панели, например 3.1.0): ' release
    [[ $release =~ ^v?3\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.-]+)?$ ]] || die 'Эта версия установщика рассчитана на Remnawave 3.x.'
    read -rsp 'API-токен Remnawave: ' PANEL_TOKEN
    printf '\n'
    [[ $PANEL_TOKEN =~ ^[a-zA-Z0-9._~+%=/:-]{16,2048}$ ]] || die 'Недопустимый формат API-токена.'
    read -rsp 'WEBHOOK_SECRET_HEADER с панели (от 32 букв/цифр): ' PANEL_SECRET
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
    local domain=$1 secret=$2
    mkdir -p -- "$SHOP/cabinet"
    install -m 600 "$ROOT/templates/cabinet.yml" "$SHOP/cabinet/docker-compose.yml"
    env_set "$SHOP/cabinet/.env" API_URL http://remnashop:5000
    env_set "$SHOP/cabinet/.env" CABINET_PROXY_SECRET "$secret"
    env_set "$SHOP/.env" CABINET_DOMAIN "$domain"
    env_set "$SHOP/.env" CABINET_PROXY_SECRET "$secret"
}
install_stack() {
    local shop_domain cabinet_domain secret service target stage
    if [[ -f $SHOP/.env || -f $SHOP/docker-compose.yml ]]; then
        need_shop
        say 'Существующая конфигурация обнаружена. Продолжаем запуск с её настройками.'
        if cabinet_exists; then
            start_services
            register_version "$ROOT" "$VERSION"
            setup_proxy
            show_webhook_hint
        else
            add_cabinet
        fi
        return
    fi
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
    [[ ! -e $SHOP ]] || die "Каталог $SHOP уже существует. Проверьте конфигурацию."
    target=$SHOP
    stage=$(mktemp -d "$target.stage.XXXXXX")
    (
        trap 'if [[ -d $stage ]]; then rm -rf -- "$stage"; fi' EXIT
        SHOP=$stage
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
    start_services
    register_version "$ROOT" "$VERSION"
    setup_proxy
    show_webhook_hint
}
start_services() {
    if ! docker network inspect "$NETWORK" >/dev/null 2>&1; then docker network create "$NETWORK" >/dev/null; fi
    shop config -q
    if cabinet_exists; then cabinet config -q; fi
    shop up -d
    wait_http http://127.0.0.1:5000/readyz
    if cabinet_exists; then
        cabinet up -d
        wait_http http://127.0.0.1:5010/
    fi
}
add_cabinet() {
    local domain secret existing
    if cabinet_exists; then die 'Compose кабинета уже существует. Воспользуйтесь пунктом прокси или перезапуска.'; fi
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
    if shop config -q && shop up -d --pull never && wait_http http://127.0.0.1:5000/readyz; then
        show_webhook_hint
    else
        cp -p -- "$backup" "$SHOP/.env"
        shop up -d --pull never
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
    read -rp 'Логин владельца: ' login
    read -rsp 'Пароль владельца (от 24 символов, A–Z, a–z и цифра): ' pass; printf '\n'
    read -rsp 'Повторите пароль: ' again; printf '\n'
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
    shop ps
    if cabinet_exists; then cabinet ps; fi
    verify_proxy
    if ! telegram_status; then
        say 'Проверьте токен бота и маршрутизацию /api/v1/telegram.'
        return 1
    fi
}
restart_stack() {
    confirm 'Перезапустить контейнеры проекта Remnashop?' || return 0
    shop restart
    if cabinet_exists; then cabinet restart; fi
    wait_http http://127.0.0.1:5000/readyz
}
backup_stack() {
    local out
    mkdir -p -- "$DATA/backups"
    out=$(mktemp -d "$DATA/backups/$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
    trap 'say "Копия не завершена: $out" >&2' ERR
    local -a config=(.env docker-compose.yml)
    if cabinet_exists; then config+=(cabinet); fi
    (cd -- "$SHOP" && tar -czf "$out/config.tar.gz" "${config[@]}")
    shop exec -T remnashop-db sh -c 'exec pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > "$out/database.dump"
    shop exec -T remnashop-db pg_restore -l < "$out/database.dump" >/dev/null
    shop exec -T remnashop tar --exclude=./backups -C /opt/remnashop/media -cf - . | gzip > "$out/media.tar.gz"
    (cd -- "$out" && sha256sum config.tar.gz database.dump media.tar.gz > SHA256SUMS)
    trap - ERR
    say "Копия создана: $out"
}
