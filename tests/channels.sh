#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
DATA="$tmp/data"
INSTALLER_LINK="$tmp/bin/remnashop-installer"

test "$(printf '\n' | choose_channel)" = stable
test "$(printf '2\n' | choose_channel)" = prerelease
test "$(read_channel)" = ''
version_newer 0.0.2-rc.12 0.0.2-rc.2
if version_newer 0.0.2-rc.2 0.0.2-rc.12; then exit 1; fi

fixture() {
    cat <<'JSON'
[
  {"tag_name":"v9.0.0-rc.1","target_commitish":"dev","draft":true,"prerelease":true},
  {"tag_name":"v2.0.0","target_commitish":"main","draft":false,"prerelease":false},
  {"tag_name":"v3.0.0-rc.1","target_commitish":"main","draft":false,"prerelease":true},
  {"tag_name":"v0.0.2-rc.12","target_commitish":"dev","draft":false,"prerelease":true,"assets":[{"name":"remnashop-installer-v0.0.2-rc.12.tar.gz"},{"name":"remnashop-installer-v0.0.2-rc.12.tar.gz.sha256"}]}
]
JSON
}
curl() {
    case ${*: -1} in
        */releases/latest)
            printf '%s\n' '{"tag_name":"v0.0.1","draft":false,"prerelease":false,"assets":[{"name":"remnashop-installer-v0.0.1.tar.gz"},{"name":"remnashop-installer-v0.0.1.tar.gz.sha256"}]}' ;;
        */releases\?per_page=100) fixture ;;
        *) return 1 ;;
    esac
}
test "$(fetch_release_tag stable)" = v0.0.1
test "$(fetch_release_tag prerelease)" = v0.0.2-rc.12

tar -C "$root" -czf "$tmp/package.tar.gz" install.sh lib templates
sha256sum "$tmp/package.tar.gz" > "$tmp/package.sha256"
curl() {
    local dest=''
    while (( $# > 1 )); do
        if [[ $1 == -o ]]; then dest=$2; shift; fi
        shift
    done
    case $1 in
        *.tar.gz) cp -- "$tmp/package.tar.gz" "$dest" ;;
        *.sha256) cp -- "$tmp/package.sha256" "$dest" ;;
        *) return 1 ;;
    esac
}
install_release_tag "v$VERSION"
test "$(bash "$INSTALLER_LINK" --version)" = "$VERSION"
active_path=$(readlink "$INSTALLER_LINK")
printf '%064d\n' 0 > "$tmp/package.sha256"
if (install_release_tag "v$VERSION"); then exit 1; fi
test "$(readlink "$INSTALLER_LINK")" = "$active_path"

install_release_tag() { printf '%s\n' "$1" > "$DATA/installed-test"; }
active_version() { printf '0.0.2-rc.12\n'; }
fetch_release_tag() {
    case $1 in stable) printf 'v0.0.1\n';; prerelease) printf 'v0.0.2-rc.12\n';; esac
}
switch_installer prerelease first
test "$(read_channel)" = prerelease
test "$(cat "$DATA/installed-test")" = v0.0.2-rc.12
printf 'y\n' | switch_installer stable switch
test "$(read_channel)" = stable
test "$(cat "$DATA/installed-test")" = v0.0.1

install_release_tag() { return 1; }
if switch_installer prerelease first; then exit 1; fi
test "$(read_channel)" = stable
printf 'Release channel tests passed.\n'
