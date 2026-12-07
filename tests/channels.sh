#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=install.sh
source "$root/install.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
fixtures=$tmp
DATA="$tmp/data"
INSTALLER_LINK="$tmp/bin/remnashop-installer"

test "$(printf '\n' | choose_channel)" = stable
test "$(printf '2\n' | choose_channel)" = prerelease
test "$(read_channel)" = ''
version_newer 0.0.2-rc.12 0.0.2-rc.2
if version_newer 0.0.2-rc.2 0.0.2-rc.12; then exit 1; fi

# An invalid state path must not activate a release or swallow the channel file.
(
    DATA="$tmp/bad-state"
    mkdir -p "$DATA/channel"
    fetch_release_tag() { say v0.0.2; }
    active_version() { say 0.0.1; }
    install_release_tag() { touch "$DATA/activated"; }
    test -z "$(read_channel 2>&1)"
    if (switch_installer stable first); then exit 1; fi
    test ! -e "$DATA/activated"
    test -z "$(ls -A "$DATA/channel")"
)

fixture() {
    cat <<'JSON'
[
  {"tag_name":"v9.0.0-rc.1","target_commitish":"dev","draft":true,"prerelease":true},
  {"tag_name":"v2.0.0","target_commitish":"main","draft":false,"prerelease":false},
  {"tag_name":"v3.0.0-rc.1","target_commitish":"main","draft":false,"prerelease":true},
  {"tag_name":"v0.0.2-rc.3","target_commitish":"dev","draft":false,"prerelease":true,"assets":[{"name":"remnashop-installer-v0.0.2-rc.3.tar.gz"},{"name":"remnashop-installer-v0.0.2-rc.3.tar.gz.sha256"}]}
]
JSON
}
curl() {
    local dest=''
    while (( $# > 1 )); do
        if [[ $1 == -o ]]; then dest=$2; shift; fi
        shift
    done
    case ${*: -1} in
        */releases/latest)
            printf '%s\n' '{"tag_name":"v0.0.2","draft":false,"prerelease":false,"assets":[{"name":"remnashop-installer-v0.0.2.tar.gz"},{"name":"remnashop-installer-v0.0.2.tar.gz.sha256"}]}' ;;
        */releases\?per_page=100) fixture ;;
        */download/v0.0.2/*.tar.gz) cp -- "$fixtures/stable.tar.gz" "$dest" ;;
        */download/v0.0.2/*.sha256) cp -- "$fixtures/stable.sha256" "$dest" ;;
        */download/v0.0.2-rc.3/*.tar.gz) cp -- "$fixtures/package.tar.gz" "$dest" ;;
        */download/v0.0.2-rc.3/*.sha256) cp -- "$fixtures/package.sha256" "$dest" ;;
        *) return 1 ;;
    esac
}
test "$(fetch_release_tag stable)" = v0.0.2
test "$(fetch_release_tag prerelease)" = v0.0.2-rc.3

mkdir "$tmp/preview-source"
sed 's/^VERSION=.*/VERSION=0.0.2-rc.3/' "$root/install.sh" > "$tmp/preview-source/install.sh"
cp -R -- "$root/lib" "$root/templates" "$tmp/preview-source/"
tar -C "$tmp/preview-source" -czf "$tmp/package.tar.gz" install.sh lib templates
sha256sum "$tmp/package.tar.gz" > "$tmp/package.sha256"
mkdir "$tmp/stable-source"
sed 's/^VERSION=.*/VERSION=0.0.2/' "$root/install.sh" > "$tmp/stable-source/install.sh"
cp -R -- "$root/lib" "$root/templates" "$tmp/stable-source/"
tar -C "$tmp/stable-source" -czf "$tmp/stable.tar.gz" install.sh lib templates
sha256sum "$tmp/stable.tar.gz" > "$tmp/stable.sha256"

switch_installer prerelease first
test "$(read_channel)" = prerelease
test "$(bash "$INSTALLER_LINK" --version)" = 0.0.2-rc.3
printf 'y\n' | switch_installer stable switch
test "$(read_channel)" = stable
test "$(bash "$INSTALLER_LINK" --version)" = 0.0.2
active_path=$(readlink "$INSTALLER_LINK")
previous_record=$(cat "$DATA/previous-installer")
(
    mv() {
        if [[ ${*: -1} == "$DATA/channel" ]]; then return 42; fi
        command mv "$@"
    }
    if switch_installer prerelease first; then exit 1; fi
)
test "$(readlink "$INSTALLER_LINK")" = "$active_path"
test "$(read_channel)" = stable
test "$(cat "$DATA/previous-installer")" = "$previous_record"

printf '%064d\n' 0 > "$tmp/package.sha256"
if (switch_installer prerelease first); then exit 1; fi
test "$(readlink "$INSTALLER_LINK")" = "$active_path"
test "$(read_channel)" = stable
printf 'Release channel tests passed.\n'
