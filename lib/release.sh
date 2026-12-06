#!/usr/bin/env bash

INSTALLER_LINK=/usr/local/bin/remnashop-installer

valid_version() {
    [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]]
}
version_newer() {
    valid_version "$1" && valid_version "$2" && [[ $1 != "$2" ]] || return 1
    if [[ ${1%%-*} == "${2%%-*}" && ( $1 == *-* || $2 == *-* ) ]]; then
        if [[ $1 != *-* ]]; then return 0; fi
        if [[ $2 != *-* ]]; then return 1; fi
    fi
    [[ $(printf '%s\n' "$1" "$2" | sort -V | tail -n 1) == "$1" ]]
}
component_tag() { [[ $1 =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

component_remote() {
    timeout 28 python3 - "$@" <<'PY'
import hashlib
import json
import re
import sys
from urllib.error import URLError
from urllib.request import Request, urlopen

component, installed, image_id, arch, os = sys.argv[1:]
repo = {"shop": "remnashop", "cabinet": "cabinet"}[component]
image = {"shop": "remnashop", "cabinet": "remnashop-cabinet"}[component]
api = f"https://api.github.com/repos/remnashop/{repo}/releases"
registry = f"https://ghcr.io/v2/remnashop/{image}/manifests"
accept = ", ".join((
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.docker.distribution.manifest.v2+json",
))

def fetch(url, manifest=False, **headers):
    headers["User-Agent"] = "remnashop-installer"
    with urlopen(Request(url, headers=headers), timeout=3) as response:
        if not manifest:
            return json.load(response)
        raw = response.read()
        return json.loads(raw), "sha256:" + hashlib.sha256(raw).hexdigest()

def stable(release):
    tag = release.get("tag_name", "")
    if not release.get("prerelease") and not release.get("draft") and re.fullmatch(r"v\d+\.\d+\.\d+", tag, re.ASCII):
        return tag
    return None

def matches(tag, token):
    manifest, manifest_id = fetch(f"{registry}/{tag}", manifest=True, Accept=accept, Authorization=f"Bearer {token}")
    if manifest_id == image_id:
        return True
    if "manifests" not in manifest:
        return manifest.get("config", {}).get("digest") == image_id
    for candidate in manifest["manifests"]:
        platform = candidate.get("platform", {})
        digest = candidate.get("digest", "")
        if platform.get("os") != "linux" or (arch != "-" and platform.get("architecture") != arch) or os not in ("-", "linux"):
            continue
        if digest == image_id or (re.fullmatch(r"sha256:[a-f0-9]{64}", digest) and matches(digest, token)):
            return True
    return False

latest = stable(fetch(f"{api}/latest"))
if not latest:
    sys.exit(1)
if installed == "?" and re.fullmatch(r"sha256:[a-f0-9]{64}", image_id):
    try:
        token = fetch(f"https://ghcr.io/token?service=ghcr.io&scope=repository:remnashop/{image}:pull")["token"]
        if matches(latest, token):
            installed = latest
        else:
            for release in fetch(f"{api}?per_page=8"):
                tag = stable(release)
                try:
                    if tag and tag != latest and matches(tag, token):
                        installed = tag
                        break
                except URLError:
                    continue
    except (URLError, TimeoutError, ValueError, KeyError):
        pass
print(installed, latest)
PY
}
register_version() (
    local src=$1 release=$2 target parent link current stage link_tmp
    valid_version "$release" || die 'Недопустимый номер версии.'
    parent="$DATA/releases"
    target="$parent/$release"
    link=$INSTALLER_LINK
    mkdir -p -- "$parent" "$(dirname -- "$link")" || return
    if [[ -e $link || -L $link ]]; then
        [[ -L $link ]] || die "Файл $link уже существует."
        current=$(readlink -- "$link") || return
        [[ $current == "$parent/"*/install.sh ]] || die "Файл $link относится к другой установке."
        if [[ $current != "$target/install.sh" ]]; then printf '%s\n' "$current" > "$DATA/previous-installer" || return; fi
    fi
    stage=$(mktemp -d "$parent/.stage.XXXXXX") || return
    trap 'rm -rf -- "$stage" "${link_tmp:-}"' EXIT
    link_tmp=$(mktemp -d "$(dirname -- "$link")/.remnashop-installer.XXXXXX") || return
    if [[ ! -d $target ]]; then
        install -m 755 "$src/install.sh" "$stage/install.sh" || return
        cp -R -- "$src/lib" "$src/templates" "$stage/" || return
        chmod 755 "$stage" || return
        bash "$stage/install.sh" --version | grep -Fx "$release" >/dev/null || return
        mv -T -- "$stage" "$target" || return
    else
        bash "$target/install.sh" --version | grep -Fx "$release" >/dev/null || return
    fi
    ln -s -- "$target/install.sh" "$link_tmp/remnashop-installer" || return
    mv -Tf -- "$link_tmp/remnashop-installer" "$link" || return
    say "Команда установлена: $link"
)
read_channel() {
    local channel
    if [[ -r $DATA/channel ]] && read -r channel < "$DATA/channel"; then
        case "$channel" in stable|prerelease) printf '%s\n' "$channel";; esac
    fi
}
choose_channel() {
    local choice
    printf '\n' >&2
    printf '%s\n' 'Канал установщика' '1. Release — стабильный (по умолчанию)' '2. Pre-release — предварительный из dev' '0. Выход' >&2
    read -rp 'Выбор: ' choice || return 1
    case ${choice:-1} in
        1) printf 'stable\n' ;;
        2) printf 'prerelease\n' ;;
        0) return 1 ;;
        *) say 'Неизвестный канал.' >&2; return 1 ;;
    esac
}
fetch_release_tag() {
    local channel=$1 path
    case $channel in
        stable) path=releases/latest ;;
        prerelease) path='releases?per_page=100' ;;
        *) return 1 ;;
    esac
    curl -fsS --proto '=https' --max-time 15 "https://api.github.com/repos/$GITHUB_REPO/$path" |
        python3 -c '
import json
import re
import sys

mode = sys.argv[1]
data = json.load(sys.stdin)
pattern = r"v(\d+)\.(\d+)\.(\d+)"
if mode == "prerelease":
    pattern += r"-(alpha|beta|rc)\.(\d+)"
result = []
for release in (data if mode == "prerelease" else [data]):
    tag = release.get("tag_name", "")
    match = re.fullmatch(pattern, tag)
    if not match or release.get("draft") or release.get("prerelease") != (mode == "prerelease"):
        continue
    if mode == "prerelease" and release.get("target_commitish") != "dev":
        continue
    name = f"remnashop-installer-{tag}.tar.gz"
    assets = {asset["name"] for asset in release.get("assets", [])}
    if not {name, f"{name}.sha256"} <= assets:
        continue
    key = tuple(map(int, match.groups()[:3]))
    if mode == "prerelease":
        key += ({"alpha": 0, "beta": 1, "rc": 2}[match[4]], int(match[5]))
    result.append((key, tag))
if not result:
    sys.exit("В этом канале нет опубликованного релиза с архивом и SHA-256.")
print(max(result)[1])
' "$channel"
}
active_version() {
    local active
    active=$(readlink -f "$INSTALLER_LINK" 2>/dev/null || true)
    if [[ $active == "$DATA/releases/"*/install.sh && -x $active ]]; then
        bash "$active" --version
    else
        say "$VERSION"
    fi
}
install_release_tag() (
    local tag=$1 tmp artifact url expected actual
    local version=${tag#v}
    [[ $tag == v* ]] && valid_version "$version" || die 'GitHub вернул неподдерживаемый тег.'
    tmp=$(mktemp -d) || return
    trap 'rm -rf -- "$tmp"' EXIT
    artifact="remnashop-installer-$tag.tar.gz"
    url="https://github.com/$GITHUB_REPO/releases/download/$tag"
    curl -fsSL --proto '=https' --max-time 60 -o "$tmp/$artifact" "$url/$artifact" || return
    curl -fsSL --proto '=https' --max-time 20 -o "$tmp/$artifact.sha256" "$url/$artifact.sha256" || return
    read -r expected _ < "$tmp/$artifact.sha256" || return
    [[ $expected =~ ^[0-9a-f]{64}$ ]] || die 'Формат контрольной суммы неверен.'
    actual=$(sha256sum "$tmp/$artifact" | cut -d ' ' -f 1) || return
    [[ $actual == "$expected" ]] || die 'Контрольная сумма архива не совпадает.'
    mkdir "$tmp/source" || return
    python3 - "$tmp/$artifact" "$tmp/source" <<'PY' || return
import pathlib
import sys
import tarfile

archive, destination = sys.argv[1:]
allowed = {
    "install.sh", "lib/stack.sh", "lib/proxy.sh", "lib/release.sh",
    "templates/shop.yml", "templates/cabinet.yml",
}
with tarfile.open(archive, "r:gz") as package:
    wanted = {}
    for entry in package.getmembers():
        name = entry.name.removeprefix("./")
        if name in allowed:
            if not entry.isfile() or name in wanted or entry.size > 2_000_000:
                raise SystemExit("Некорректный архив релиза.")
            wanted[name] = entry
    if set(wanted) != allowed:
        raise SystemExit("В релизе отсутствуют обязательные файлы.")
    for name, entry in wanted.items():
        path = pathlib.Path(destination, name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(package.extractfile(entry).read())
PY
    bash -n "$tmp/source/install.sh" || return
    register_version "$tmp/source" "$version"
)
switch_installer() {
    local channel=$1 action=$2 tag version active previous staged
    tag=$(fetch_release_tag "$channel") || return
    version=${tag#v}
    active=$(active_version) || return
    if [[ $action == update ]] && ! version_newer "$version" "$active"; then
        say "Установщик $active уже актуален для канала $channel."
        return
    fi
    if [[ $action != first ]]; then
        confirm "Канал $channel, версия $active → $version. Применить?" || return 0
    fi
    mkdir -p -- "$DATA" || return
    staged=$(mktemp "$DATA/.channel.XXXXXX") || return
    printf '%s\n' "$channel" > "$staged" || return
    if ! install_release_tag "$tag"; then
        rm -f -- "$staged"
        return 1
    fi
    mv -f -- "$staged" "$DATA/channel" || return
    previous=$(read_channel)
    say "Активный канал: $previous ($tag)."
    if [[ $action != first ]]; then say 'Закройте меню и запустите remnashop-installer снова.'; fi
}
initialize_channel() (
    local channel
    mkdir -p -- "$DATA" || return
    exec 9>"$DATA/operation.lock" || return
    flock -n 9 || die 'В другом окне уже выполняется операция.'
    if [[ -n $(read_channel) ]]; then return; fi
    channel=$(choose_channel) || return 1
    switch_installer "$channel" first
)
update_installer() {
    local current choice
    current=$(read_channel)
    printf '\n'
    printf '%s\n' "Канал: ${current:-не выбран}" '1. Обновить выбранный канал' '2. Перейти на Release' '3. Перейти на Pre-release' '0. Назад'
    read -rp 'Выбор: ' choice
    case $choice in
        1)
            if [[ -z $current ]]; then current=$(choose_channel) || return 0; fi
            if [[ -n $(read_channel) ]]; then switch_installer "$current" update
            else switch_installer "$current" switch; fi
            ;;
        2) switch_installer stable switch ;;
        3) switch_installer prerelease switch ;;
        0) return 0 ;;
        *) die 'Неизвестное действие.' ;;
    esac
}
