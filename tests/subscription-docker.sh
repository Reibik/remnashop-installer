#!/usr/bin/env bash
# Standalone CI fixture: no panel credentials, subscription requests or host changes.
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"
tmp=$(mktemp -d)
DATA="$tmp/data"
PAGE_HOME="$tmp/test/subscription"
PAGE_REPO="local/ri-page-test-$$"
mkdir "$DATA"
if docker container inspect "$PAGE_SERVICE" >/dev/null 2>&1; then die 'Page already exists'; fi
cleanup() {
    docker rm -f "$PAGE_SERVICE" "ri-neighbor-$$" >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
for v in 1.1.0 1.1.1 1.1.2; do
    docker build -q -t "$PAGE_REPO:v$v" - <<EOF
FROM alpine:3.22
LABEL test.version=$v
HEALTHCHECK --interval=1s --timeout=2s --retries=2 CMD test "$v" != 1.1.2 && test -s /opt/app/frontend/assets/remnashop.json
CMD ["sleep","300"]
EOF
done
# Exercise real Docker Compose, replacing only the registry operation.
docker() {
    if [[ $1 == pull && $2 == "$PAGE_REPO:"* ]]; then command docker image inspect "$2" >/dev/null
    else command docker "$@"; fi
}
page_install v1.1.0 < <(printf 'sub.example.org\nweb.example.org\n1\npanel.example.org\ny\nfixture-only-token-12345\n')
test "$(stat -c '%a' "$PAGE_HOME/.env")" = 600
grep -Fq 'https://web.example.org' "$PAGE_HOME/remnashop.json"
check=$(sha256sum "$PAGE_HOME/.env" "$PAGE_HOME/remnashop.json" "$PAGE_HOME/docker-compose.yml")
page_update v1.1.0 v1.1.1 <<< y
test "$(docker inspect -f '{{.Config.Image}}' "$PAGE_SERVICE")" = "$PAGE_REPO:v1.1.1"
if (set -e; page_update v1.1.1 v1.1.2 <<< y); then exit 1; fi
test "$(docker inspect -f '{{.Config.Image}}' "$PAGE_SERVICE")" = "$PAGE_REPO:v1.1.1"
test "$check" = "$(sha256sum "$PAGE_HOME/.env" "$PAGE_HOME/remnashop.json" "$PAGE_HOME/docker-compose.yml")"
docker rm -f "$PAGE_SERVICE"
# Same layout as a shared Remnawave project with :latest and a JSON bind mount.
docker image tag "$PAGE_REPO:v1.1.0" "$PAGE_REPO:latest"
cat > "$tmp/docker-compose.yml" <<YAML
name: ri-shared-$$
services:
  neighbor:
    image: $PAGE_REPO:v1.1.0
    container_name: ri-neighbor-$$
    healthcheck: {test: ["CMD", "true"], interval: 1s, timeout: 2s, retries: 3}
  $PAGE_SERVICE:
    image: $PAGE_REPO:latest
    container_name: $PAGE_SERVICE
    volumes:
      - $PAGE_HOME/remnashop.json:/opt/app/frontend/assets/remnashop.json:ro
YAML
docker compose -f "$tmp/docker-compose.yml" up -d --wait --wait-timeout 30
neighbor=$(docker inspect -f '{{.Id}}' "ri-neighbor-$$")
page_update v1.1.0 v1.1.1 <<< y
page_verify "$(docker image inspect -f '{{.Id}}' "$PAGE_REPO:v1.1.1")"
if (set -e; page_update v1.1.1 v1.1.2 <<< y); then exit 1; fi
page_verify "$(docker image inspect -f '{{.Id}}' "$PAGE_REPO:v1.1.1")"
test "$neighbor" = "$(docker inspect -f '{{.Id}}' "ri-neighbor-$$")"
echo 'Subscription install, upgrade, failure recovery and shared Compose checks passed.'
