#!/usr/bin/env bash

render_nginx_http() {
    cat <<NGINX
server {
    listen 80;
    listen [::]:80;
    server_name $1${2:+ $2};
    location ^~ /.well-known/acme-challenge/ { root /var/www/remnashop-acme; }
    location / { return 301 https://\$host\$request_uri; }
}
NGINX
}
render_proxy() {
    local proxy=$1 domain=$2 web=$3 email=${4:-}
    if [[ $proxy == caddy ]]; then
        local tls=''
        [[ -z $email ]] || tls="    tls $email"
        cat <<CADDY
$domain {
$tls
    encode gzip
    @bootstrap path /api/v1/auth/bootstrap /api/v1/auth/bootstrap/*
    @telegram path /api/v1/telegram
    @metrics path /metrics
    handle @bootstrap {
        respond 403
    }
    handle @metrics {
        respond 404
    }
    handle @telegram {
        reverse_proxy 127.0.0.1:5001
    }
    handle {
        reverse_proxy 127.0.0.1:5000
    }
}
CADDY
        if [[ -n $web ]]; then
            cat <<CADDY
$web {
$tls
    encode gzip
    reverse_proxy 127.0.0.1:5010
}
CADDY
        fi
        return
    fi
    if [[ $proxy != nginx ]]; then return 1; fi
    render_nginx_http "$domain" "$web"
    cat <<NGINX
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name $domain;
    ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
    client_max_body_size 64m;
    proxy_http_version 1.1;
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Host \$host;
    location ^~ /api/v1/auth/bootstrap { return 403; }
    location = /metrics { return 404; }
    location = /api/v1/telegram { proxy_pass http://127.0.0.1:5001; }
    location / { proxy_pass http://127.0.0.1:5000; }
}
NGINX
    if [[ -n $web ]]; then
        cat <<NGINX
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name $web;
    ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
    proxy_http_version 1.1;
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Host \$host;
    location / { proxy_pass http://127.0.0.1:5010; }
}
NGINX
    fi
}
check_proxy_input() {
    local domain=$1 web=$2
    valid_domain "$domain" && { [[ -z $web ]] || { valid_domain "$web" && [[ $domain != "$web" ]]; }; } ||
        die 'Проверьте APP_DOMAIN и CABINET_DOMAIN в .env.'
    getent ahosts "$domain" | awk 'NR==1 {print $1;seen=1} END{exit !seen}' || die "DNS не разрешает $domain."
    if [[ -n $web ]]; then
        getent ahosts "$web" | awk 'NR==1 {print $1;seen=1} END{exit !seen}' || die "DNS не разрешает $web."
    fi
}
no_web_listener() {
    local listeners
    listeners=$(ss -H -ltn '( sport = :80 or sport = :443 )')
    if [[ -n $listeners ]]; then
        ss -ltnp '( sport = :80 or sport = :443 )'
        if docker info >/dev/null 2>&1; then
            docker ps --format '{{.Names}} {{.Ports}}' | grep -Ei 'nginx|caddy|traefik|:443|:80' || true
        fi
        say '80/443 уже заняты. Для существующего прокси используйте режим 3.' >&2
        return 1
    fi
}
verify_proxy() {
    local domain web code
    domain=$(env_get "$SHOP/.env" APP_DOMAIN)
    web=$(env_get "$SHOP/.env" CABINET_DOMAIN)
    valid_domain "$domain" || die 'APP_DOMAIN некорректен.'
    curl -fsS --max-time 12 -o /dev/null -- "https://$domain/api/v1/auth/status" || return 1
    code=$(curl -sS --max-time 12 -o /dev/null -w '%{http_code}' \
        -X POST -H 'Content-Type: application/json' --data '{}' -- "https://$domain/api/v1/auth/bootstrap") || return 1
    [[ $code == 403 || $code == 404 ]] || die 'Закройте публичный маршрут /api/v1/auth/bootstrap в прокси.'
    if [[ -n $web ]]; then
        valid_domain "$web" || die 'CABINET_DOMAIN некорректен.'
        curl -fsS --max-time 12 -- "https://$web/api/auth/methods" |
            python3 -c 'import json,sys; v=json.load(sys.stdin); assert isinstance(v.get("telegram_webapp"),bool)' || return 1
        say "Кабинет: HTTPS и API OK — https://$web/"
    fi
    say "Панель: HTTPS OK, публичное создание владельца закрыто — https://$domain/"
}
install_caddy() (
    local domain=$1 web=$2 email=$3
    local config=/etc/caddy/Caddyfile saved candidate
    if [[ ! -e $DATA/managed-caddy ]]; then
        [[ ! -e $config ]] || die 'Caddy уже настроен. Используйте существующий прокси.'
        no_web_listener
    fi
    if ! command -v caddy >/dev/null; then
        apt-get update
        apt-get install -y -- caddy
    fi
    touch "$DATA/managed-caddy"
    candidate=$(mktemp "$DATA/caddy.XXXXXX")
    saved=$(mktemp "$DATA/previous-caddy.XXXXXX")
    cp -p -- "$config" "$saved"
    trap 'rc=$?; if ((rc)); then cp -p -- "$saved" "$config"; systemctl reload caddy || true; fi' EXIT
    render_proxy caddy "$domain" "$web" "$email" > "$candidate"
    caddy validate --config "$candidate" --adapter caddyfile
    install -m 644 "$candidate" "$config"
    systemctl enable --now caddy
    systemctl reload caddy
    wait_http "https://$domain/api/v1/auth/status"
    verify_proxy
)
install_nginx() (
    local domain=$1 web=$2 email=$3
    local config=/etc/nginx/conf.d/remnashop-installer.conf saved candidate
    local -a certificate_domains=(-d "$domain")
    if [[ -n $web ]]; then certificate_domains+=(-d "$web"); fi
    if [[ ! -e $DATA/managed-nginx ]]; then
        [[ ! -d /etc/nginx && ! -e $config ]] || die 'Nginx уже настроен. Используйте существующий прокси.'
        no_web_listener
    fi
    apt-get update
    apt-get install -y -- nginx certbot
    touch "$DATA/managed-nginx"
    mkdir -p -- /var/www/remnashop-acme
    chmod 755 /var/www/remnashop-acme
    saved=$(mktemp "$DATA/previous-nginx.XXXXXX")
    candidate=$(mktemp "$DATA/nginx.XXXXXX")
    if [[ -f $config ]]; then cp -p -- "$config" "$saved"; fi
    trap 'rc=$?; if ((rc)); then if [[ -s $saved ]]; then cp -p -- "$saved" "$config"; else rm -f -- "$config"; fi; nginx -t && systemctl reload nginx || true; fi' EXIT
    if [[ ! -s $saved ]]; then
        render_nginx_http "$domain" "$web" > "$candidate"
        install -m 644 "$candidate" "$config"
        nginx -t
        systemctl enable --now nginx
        systemctl reload nginx
    fi
    certbot certonly --webroot -w /var/www/remnashop-acme --non-interactive --agree-tos \
        --email "$email" --keep-until-expiring --cert-name "$domain" "${certificate_domains[@]}"
    render_proxy nginx "$domain" "$web" > "$candidate"
    install -m 644 "$candidate" "$config"
    nginx -t
    systemctl reload nginx
    verify_proxy
    local renew_hook="$DATA/reload-nginx"
    cat > "$renew_hook" <<HOOK
#!/bin/sh
set -eu
[ "\${RENEWED_LINEAGE:-}" = "/etc/letsencrypt/live/$domain" ] || exit 0
nginx -t
systemctl reload nginx
HOOK
    install -m 755 "$renew_hook" /etc/letsencrypt/renewal-hooks/deploy/50-remnashop-installer-nginx
    systemctl enable --now certbot.timer
)
setup_proxy() {
    local domain web choice email
    domain=$(env_get "$SHOP/.env" APP_DOMAIN)
    web=$(env_get "$SHOP/.env" CABINET_DOMAIN)
    printf '%s\n' '1. Caddy' '2. Nginx + Certbot' '3. Существующий прокси' '4. Проверить HTTPS' '0. Назад'
    tui_read 'Выбор: ' choice
    case $choice in
        0) return 0 ;;
        4) verify_proxy; return ;;
        1|2|3) check_proxy_input "$domain" "$web" ;;
        *) die 'Неизвестный вариант.' ;;
    esac
    if [[ $choice == 3 ]]; then
        mkdir -p -- "$DATA/proxy-examples"
        render_proxy caddy "$domain" "$web" > "$DATA/proxy-examples/Caddyfile"
        render_proxy nginx "$domain" "$web" > "$DATA/proxy-examples/nginx.conf"
        say "Примеры для прокси на хосте сохранены в $DATA/proxy-examples."
        say 'Для прокси в Docker используйте общую сеть remnawave-network и имена контейнеров.'
        say 'Сохраните существующие сайты. Перед публикацией заблокируйте /api/v1/auth/bootstrap.'
        return
    fi
    tui_read "Email для Let's Encrypt: " email
    [[ $email =~ ^[a-zA-Z0-9._+%-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || die 'Некорректный email.'
    if [[ $choice == 1 ]]; then install_caddy "$domain" "$web" "$email"; else install_nginx "$domain" "$web" "$email"; fi
}
