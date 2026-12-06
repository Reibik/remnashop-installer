#!/usr/bin/env bash

version_newer() {
    [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $2 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $1 != "$2" ]] || return 1
    [[ $(printf '%s\n' "$1" "$2" | sort -V | tail -n 1) == "$1" ]]
}
register_version() (
    local src=$1 release=$2 target parent link current stage link_tmp
    [[ $release =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'Недопустимый номер версии.'
    parent="$DATA/releases"
    target="$parent/$release"
    link=/usr/local/bin/remnashop-installer
    mkdir -p -- "$parent" "$(dirname -- "$link")"
    if [[ -e $link || -L $link ]]; then
        [[ -L $link ]] || die "Файл $link уже существует."
        current=$(readlink -- "$link")
        [[ $current == "$parent/"*/install.sh ]] || die "Файл $link относится к другой установке."
        if [[ $current != "$target/install.sh" ]]; then printf '%s\n' "$current" > "$DATA/previous-installer"; fi
    fi
    stage=$(mktemp -d "$parent/.stage.XXXXXX")
    link_tmp=$(mktemp -d "$(dirname -- "$link")/.remnashop-installer.XXXXXX")
    trap 'rm -rf -- "$stage" "$link_tmp"' EXIT
    if [[ ! -d $target ]]; then
        install -m 755 "$src/install.sh" "$stage/install.sh"
        cp -R -- "$src/lib" "$src/templates" "$stage/"
        chmod 755 "$stage"
        bash "$stage/install.sh" --version | grep -Fxq "$release"
        mv -- "$stage" "$target"
    else
        bash "$target/install.sh" --version | grep -Fxq "$release"
    fi
    ln -s -- "$target/install.sh" "$link_tmp/remnashop-installer"
    mv -Tf -- "$link_tmp/remnashop-installer" "$link"
    say "Команда установлена: $link"
)
update_installer() (
    local tag version tmp artifact url expected actual active
    active=$(readlink -f /usr/local/bin/remnashop-installer 2>/dev/null || true)
    if [[ $active == "$DATA/releases/"*/install.sh && -x $active ]]; then
        active=$(bash "$active" --version)
    else
        active=$VERSION
    fi
    tag=$(curl -fsS --max-time 15 "https://api.github.com/repos/$GITHUB_REPO/releases/latest" |
        python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'GitHub не вернул поддерживаемый номер релиза.'
    version=${tag#v}
    if ! version_newer "$version" "$active"; then
        say "Версия $active уже актуальна."
        return 0
    fi
    confirm "Обновить установщик $active → $version?" || return 0
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' EXIT
    artifact="remnashop-installer-$tag.tar.gz"
    url="https://github.com/$GITHUB_REPO/releases/download/$tag"
    curl -fsSL --proto '=https' --max-time 60 -o "$tmp/$artifact" "$url/$artifact"
    curl -fsSL --proto '=https' --max-time 20 -o "$tmp/$artifact.sha256" "$url/$artifact.sha256"
    read -r expected _ < "$tmp/$artifact.sha256"
    [[ $expected =~ ^[0-9a-f]{64}$ ]] || die 'Формат контрольной суммы неверен.'
    actual=$(sha256sum "$tmp/$artifact" | cut -d ' ' -f 1)
    [[ $actual == "$expected" ]] || die 'Контрольная сумма архива не совпадает.'
    mkdir "$tmp/source"
    python3 - "$tmp/$artifact" "$tmp/source" <<'PY'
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
    bash -n "$tmp/source/install.sh"
    register_version "$tmp/source" "$version"
    say 'Закройте это меню и запустите remnashop-installer снова.'
)
