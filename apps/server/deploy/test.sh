#!/bin/bash
# Exercise the Ubuntu scripts without sudo, systemd, network, or real credentials.
set -euo pipefail
cd "$(dirname "$0")"
root=$(mktemp -d)
export root
trap 'rm -rf "$root"' EXIT
mkdir -p "$root"/{run,etc/systemd/system,usr/local/{bin,sbin},var/{lib,backups},mocks,release}
for script in install.sh r6-backup; do
    bash -n "$script"
    sed -E 's#/(var|etc|run|usr/local)/#"$root"/\1/#g' "$script" > "$root/release/$script"
done
cp r6-sync.service "$root/release/"
cd "$root/release"

cat > "$root/mocks/command" <<'MOCK'
#!/bin/bash
set -euo pipefail
case ${0##*/} in
    flock) [[ ! -f $root/locked ]] ;;
    id) [[ -f $root/user ]] ;;
    useradd) touch "$root/user" ;;
    systemctl)
        case $1 in
            is-active) [[ -f $root/active ]] ;;
            stop) rm -f "$root/active" ;;
            start) mkdir -p "$root/var/lib/r6-sync"; touch "$root/active" ;;
            daemon-reload|enable) ;;
            *) exit 1 ;;
        esac ;;
    curl)
        credential=$(<"$root/etc/r6-sync.env")
        [[ "$*" != *"${credential#*=}"* ]] || exit 1
        [[ $(cat) == "Authorization: Bearer ${credential#*=}" ]] || exit 1
        if [[ -f $root/reject ]]; then echo 401; else echo 404; fi ;;
    tar)
        [[ ! -f $root/active && ! -f $root/fail_archive ]] || exit 1
        exec /usr/bin/tar "$@" ;;
    *) exit 1 ;;
esac
MOCK
chmod 755 "$root/mocks/command"
for command in flock id useradd systemctl curl tar; do ln -s command "$root/mocks/$command"; done
export PATH="$root/mocks:$PATH"

deploy() {
    bash install.sh >> "$root/log" 2>&1
}

backup="$root/usr/local/sbin/r6-backup"
binary="$root/usr/local/bin/r6-server"
environment="$root/etc/r6-sync.env"
backups="$root/var/backups/r6-sync"
data="$root/var/lib/r6-sync"
echo version1 > r6-server
printf '%064d' 1 > token
if deploy; then exit 1; fi
[[ ! -e $binary ]] || exit 1
echo >> token
deploy
[[ -f $root/active && -x $backup && -x $binary ]] || exit 1
cp "$environment" "$root/before"
if grep -qFf token "$root/log"; then exit 1; fi

mkdir -p "$data/space/assets"
sqlite3 "$data/space/workspace.sqlite" 'CREATE TABLE events(seq); INSERT INTO events VALUES(42);'
echo content > "$data/space/assets/hash"
archive=$("$backup")
[[ -f $root/active && $archive == "$backups"/r6-sync-*.tar.gz ]] || exit 1
mkdir "$root/restore"
/usr/bin/tar -xzf "$archive" -C "$root/restore"
[[ $(sqlite3 "$root/restore/space/workspace.sqlite" 'SELECT seq FROM events;') == 42 ]] || exit 1
cmp "$root/restore/space/assets/hash" "$data/space/assets/hash"

touch "$root/locked"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
rm "$root/locked"
touch "$root/fail_archive"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
[[ -f $root/active && $(find "$backups" -type f | wc -l) -eq 1 ]] || exit 1
rm "$root/fail_archive"

echo version2 > r6-server
printf '%064d\n' 2 > token
touch "$root/reject"
if deploy; then exit 1; fi
[[ -f $root/active && $(cat "$binary") == version1 ]] || exit 1
cmp "$root/before" "$environment"
rm "$root/reject"
deploy
[[ -f $root/active && $(cat "$binary") == version2 ]] || exit 1
[[ $(find "$backups" -name '*.tar.gz' | wc -l) -eq 3 ]] || exit 1
if grep -qFf token "$root/log"; then exit 1; fi
echo '동기화 서버 설치, 백업 복구, 업데이트 실패 복원 검사 통과'
