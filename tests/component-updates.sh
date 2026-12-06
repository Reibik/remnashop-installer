#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"

test "$(component_version_text v1.1.0 v1.1.1)" = 'v1.1.0 → v1.1.1'
test "$(component_version_text v1.1.1 v1.1.1)" = 'v1.1.1'
test "$(component_version_text v1.2.0 v1.1.1)" = 'v1.2.0'
test "$(component_version_text v1.1.1 '!')" = 'v1.1.1 · сбой проверки'
component_compatible v1.1.0 v1.1.1
if component_compatible v1.0.5 v1.1.1; then exit 1; fi

fixture_digest=sha256:0123456789012345678901234567890123456789012345678901234567890123
timeout() { shift; "$@"; }
docker() {
    case $1 in
        inspect) printf '%s %s\n' "ghcr.io/remnashop/remnashop-cabinet:${image_tag:-latest}" "$fixture_digest" ;;
        image) printf 'amd64 linux\n' ;;
    esac
}
component_remote() {
    test "$1 $2 $3 $4 $5" = "cabinet ? $fixture_digest amd64 linux" || return
    printf 'v1.1.0 v1.1.1\n'
}
test "$(component_status cabinet)" = 'v1.1.0 v1.1.1'
image_tag=v1.1.1
component_remote() { printf '%s v1.1.1\n' "$2"; }
test "$(component_status cabinet)" = 'v1.1.1 v1.1.1'
component_remote() { return 1; }
test "$(component_status cabinet)" = 'v1.1.1 !'

image_tag=latest
docker() {
    case $1 in
        inspect)
            local name=${!#} image=remnashop
            if [[ $name == remnashop-cabinet ]]; then image=remnashop-cabinet; fi
            printf 'ghcr.io/remnashop/%s:latest %s\n' "$image" "$fixture_digest"
            ;;
        image) return 1 ;;
        exec)
            case "${*:2}" in
                'remnashop cat /opt/remnashop/app/__version__.py') printf '__version__ = "1.1.0"\n' ;;
                'remnashop-cabinet printenv CABINET_BUILD_TAG') printf '%s\n' "${cabinet_build:-v1.1.1}" ;;
                *) return 1 ;;
            esac ;;
    esac
}
component_remote() {
    if [[ $1 == shop ]]; then printf '%s v1.1.0\n' "$2"; else printf '%s v1.1.1\n' "$2"; fi
}
test "$(component_status shop)" = 'v1.1.0 v1.1.0'
test "$(component_status cabinet)" = 'v1.1.1 v1.1.1'
cabinet_build=v1.1.0
test "$(component_status cabinet)" = 'v1.1.0 v1.1.1'
cabinet_build=latest
test "$(component_status cabinet)" = '? v1.1.1'
test "$(component_version_text '?' v1.1.1)" = 'Неизвестна (релиз v1.1.1)'

wide=$(dashboard 92 0.0.2 stable v1.1.0 'v1.1.0 → v1.1.1' 'Версия актуальна' plain '' yes)
[[ $wide == *'U. ! Доступно обновление'* && $wide == *'v1.1.0 → v1.1.1'* ]]
printf 'Component update and version tests passed.\n'
