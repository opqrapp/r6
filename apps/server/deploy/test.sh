#!/bin/bash
# Exercise the Ubuntu scripts without sudo, systemd, network, or real credentials.
set -euo pipefail
cd "$(dirname "$0")"
root=$(mktemp -d)
export root
trap 'rm -rf "$root"' EXIT
mkdir -p "$root"/{run,etc/systemd/system,usr/local/{bin,sbin},var/{lib,backups},mocks,release,proc/123}
move=-Tf
if [[ $(uname) == Darwin ]]; then move=-fh; fi
for script in install.sh r6-backup; do
    bash -n "$script"
    sed -E -e '/R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE/b' -e 's#/(var|etc|run|usr/local|proc|opt)/#"$root"/\1/#g' -e "s/mv -Tf/mv $move/g" \
        "$script" > "$root/release/$script"
done
python3 -I test-data.py
python3 -IB -m unittest discover -s r2
bash -n r2/setup.sh
bash -n r2/install-litestream.sh
mkdir "$root/release/r2"
cp r2/{assets.py,backup.py,configure.py,restore.py,*.sh,litestream.yml,*.service,*.timer} "$root/release/r2/"
cp r6-sync.service r6-sync.socket r6-data "$root/release/"
echo test > "$root/etc/r6-google-oauth.json"
cd "$root/release"

cat > "$root/mocks/command" <<'MOCK'
#!/bin/bash
set -euo pipefail
case ${0##*/} in
    flock) [[ ! -f $root/locked && ( ${!#} != 8 || ! -f $root/r2-busy ) ]] ;;
    id) [[ -f $root/user ]] ;;
    chown) echo "$*" >> "$root/ownership" ;;
    useradd) touch "$root/user" ;;
    systemctl)
        echo "$*" >> "$root/calls"
        action=$1
        shift
        case $action in
            is-active) [[ -f $root/${!#} ]] ;;
            stop)
                for unit in "$@"; do rm -f "$root/$unit"; done ;;
            start|restart)
                for unit in "$@"; do
                    if [[ $unit == r6-litestream.service ]]; then
                        [[ -f $root/etc/r6-r2.env ]] || exit 1
                    elif [[ $unit == r6-sync.socket ]]; then
                        [[ ! -f $root/r6-sync.service ]] || exit 1
                    else
                        [[ $unit == r6-sync.service ]] || exit 1
                        if [[ -f $root/etc/systemd/system/r6-sync.socket ]]; then
                            [[ -f $root/r6-sync.socket ]] || exit 1
                            binary="$(readlink "$root/opt/r6/current")/r6-server"
                        else
                            [[ ! -f $root/r6-sync.socket ]] || exit 1
                            binary="$root/usr/local/bin/r6-server"
                        fi
                        [[ -x $binary ]] || exit 1
                        mkdir -p "$root/var/lib/r6-sync"
                        cp "$root/etc/r6-sync.env" "$root/active.env"
                        version=$(cat "$binary")
                        if [[ $version == wrong-exe ]]; then binary=/wrong; fi
                        ln -sfn "$binary" "$root/proc/123/exe"
                        if [[ $version == interrupted ]]; then kill -TERM "$PPID"; fi
                    fi
                    touch "$root/$unit"
                done ;;
            show)
                if [[ $1 == r6-litestream.service ]]; then
                    if [[ -f $root/$1 ]]; then echo active; else echo inactive; fi
                else
                    echo 123
                fi ;;
            try-restart) [[ $* == "r6-litestream.service r6-r2.timer" ]] ;;
            reset-failed) [[ ! -f $root/unloaded ]] ;;
            daemon-reload|enable|disable) ;;
            *) exit 1 ;;
        esac ;;
    curl)
        [[ ${!#} == http://127.0.0.1:8787/internal/status ]] || exit 1
        credential=$(<"$root/active.env")
        [[ "$*" != *"${credential#*=}"* && -f $root/r6-sync.service ]] || exit 1
        [[ $(cat) == "Authorization: Bearer ${credential#*=}" ]] || exit 1
        if [[ $(cat "$root/proc/123/exe") == crashing ]]; then
            # A long retry loop lets systemd hit its start limit and close the socket.
            if [[ " $* " != *" --retry-max-time 2 "* ]]; then rm -f "$root/r6-sync.socket"; fi
            exit 28
        fi
        while [[ $1 != --dump-header ]]; do shift; done
        activity=0
        if [[ -f $root/activity ]]; then activity=$(<"$root/activity"); fi
        printf 'X-R6-Transfer-Active: %s\r\n' "$activity" > "$2"
        case $(cat "$root/proc/123/exe") in
            feedback)
                cmp -s feedback.env "$root/etc/r6-feedback.env"
                cmp -s feedback.pem "$root/etc/r6-feedback-github.pem"
                printf 'X-R6-Feedback: ready\r\n' >> "$2" ;;
            duplicate)
                printf 'X-R6-Feedback: ready\r\nX-R6-Feedback: disabled\r\n' >> "$2" ;;
        esac
        if [[ -f $root/reject || $(cat "$root/proc/123/exe") == broken ]]; then echo 401; else echo 204; fi ;;
    tar)
        [[ ! -f $root/r6-litestream.service ]] || exit 1
        [[ ! -f $root/r6-sync.service && ! -f $root/r6-sync.socket && ! -f $root/fail_archive ]] || exit 1
        exec /usr/bin/tar "$@" ;;
    *) exit 1 ;;
esac
MOCK
chmod 755 "$root/mocks/command"
for command in flock id useradd chown systemctl curl tar; do ln -s command "$root/mocks/$command"; done
export PATH="$root/mocks:$PATH"

deploy() {
    : > "$root/calls"
    bash install.sh beta "${1:-handoff}" "${@:2}" > "$root/out" 2>> "$root/log"
}

backup="$root/usr/local/sbin/r6-backup"
legacy="$root/usr/local/bin/r6-server"
base="$root/opt/r6"
binary="$base/current/r6-server"
service="$root/etc/systemd/system/r6-sync.service"
environment="$root/etc/r6-sync.env"
backups="$root/var/backups/r6-sync"
data="$root/var/lib/r6-sync"
echo version1 > r6-server
printf '%064d' 1 > token
if deploy transition; then exit 1; fi
[[ ! -e $binary ]] || exit 1
echo >> token
# Refuse normal deploy over a legacy server. During transition keep its data but never restart it.
mkdir -p "$data/00000000-0000-4000-8000-000000000001"
echo legacy > "$legacy"
chmod 755 "$legacy"
echo legacy > "$service"
echo R6_SYNC_TOKEN=legacy > "$environment"
touch "$root/r6-sync.service"
ln -sfn "$legacy" "$root/proc/123/exe"
if deploy; then exit 1; fi
[[ -f $root/r6-sync.service && ! -e $binary ]] || exit 1
touch "$root/fail_archive"
if deploy transition; then exit 1; fi
[[ ! -f $root/r6-sync.service && ! -e $binary ]] || exit 1
rm "$root/fail_archive"
echo broken > r6-server
if deploy transition; then exit 1; fi
[[ ! -f $root/r6-sync.service && ! -e $root/r6-sync.socket ]] || exit 1
[[ -d $data/legacy/00000000-0000-4000-8000-000000000001 && $(cat "$data/.channel") == beta ]] || exit 1
[[ $(cat "$environment") == "R6_PROBE_TOKEN=$(cat token)" ]] || exit 1
echo version1 > r6-server
deploy transition
[[ $(cat "$root/out") == 'installed transition' && -x $backup && -x $binary ]] || exit 1
[[ -f $root/r6-sync.service && -f $root/r6-sync.socket ]] || exit 1
if deploy transition; then exit 1; fi
[[ -f $root/r6-sync.service && -f $root/r6-sync.socket ]] || exit 1
cp "$environment" "$root/before"
# A busy, unknown, unauthenticated, or locked host cannot switch releases.
echo version2 > r6-server
printf '%064d\n' 3 > token
for reason in locked reject busy unknown mismatch; do
    case $reason in
        locked|reject) touch "$root/$reason" ;;
        busy) echo 1 > "$root/activity" ;;
        unknown) echo invalid > "$root/activity" ;;
        mismatch) ln -sfn "$legacy" "$root/proc/123/exe" ;;
    esac
    if deploy; then exit 1; else code=$?; fi
    if [[ $reason != locked && $code != 75 ]]; then exit 1; fi
    if grep -Eq '^(start|stop|restart) ' "$root/calls"; then exit 1; fi
    [[ $(cat "$binary") == version1 ]] || exit 1
    cmp "$root/before" "$environment"
    if [[ $reason == mismatch ]]; then ln -sfn "$(readlink "$base/current")/r6-server" "$root/proc/123/exe"; fi
    rm -f "$root/locked" "$root/reject" "$root/activity"
done

# Authentication or executable mismatch restores the previous release and credential.
for version in broken wrong-exe crashing; do
    echo "$version" > r6-server
    echo '# candidate' >> r6-sync.service
    if deploy; then exit 1; fi
    [[ $(cat "$binary") == version1 && $(cat "$root/proc/123/exe") == version1 ]] || exit 1
    cmp "$root/before" "$environment"
    if grep -q candidate "$service"; then exit 1; fi
    [[ -f $root/r6-sync.socket ]] || exit 1
    if grep -q '^stop ' "$root/calls"; then exit 1; fi
done
mkdir "$base/releases/unrelated"
touch "$base/releases/unrelated/r6-server"
echo version2 > r6-server
for attempt in 1 2; do
    deploy
    [[ $(cat "$root/out") == 'installed handoff' && $(cat "$binary") == version2 ]] || exit 1
    [[ $(grep -E '^(start|stop|restart) ' "$root/calls") == 'restart r6-sync.service' ]] || exit 1
    [[ -f $root/r6-sync.socket && -f $root/r6-sync.service ]] || exit 1
    [[ $(cat "$base/previous/r6-server") == version1 ]] || exit 1
    if [[ $attempt == 2 ]] && grep -Eq '^(enable|daemon-reload)' "$root/calls"; then exit 1; fi
done
[[ $(cat "$environment") == "R6_PROBE_TOKEN=$(cat token)" ]] || exit 1
[[ $(find "$backups" -type f | wc -l) -eq 2 ]] || exit 1
[[ -f $base/releases/unrelated/r6-server ]] || exit 1
[[ $(find "$base/releases" -name r6-server | wc -l) -eq 3 ]] || exit 1
if grep -Eq '[0-9]{64}' "$root/log" "$root/out"; then exit 1; fi

# A local handoff preserves the VM's configuration; only CI stages a new pair.
feedback_env="$root/etc/r6-feedback.env"
feedback_key="$root/etc/r6-feedback-github.pem"
echo feedback > r6-server
if deploy handoff feedback; then exit 1; fi
cat > feedback.env <<CONFIG
R6_FEEDBACK_GITHUB_APP_ID=42
R6_FEEDBACK_GITHUB_INSTALLATION_ID=99
R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE=/etc/r6-feedback-github.pem
R6_FEEDBACK_ORIGIN=https://r6-beta.exe.xyz
R6_FEEDBACK_REVIEW_TOKEN=$(printf '%064d' 5)
CONFIG
chmod 0600 feedback.env
if deploy handoff feedback; then exit 1; fi
openssl genrsa -out feedback.pem 2048 2>/dev/null
chmod 0600 feedback.pem
cp -p feedback.env "$root/config"
cp -p feedback.pem "$root/key"
for reason in symlink hardlink destination mode origin extra key locked; do
    case $reason in
        symlink) rm feedback.pem; ln -s "$root/key" feedback.pem ;;
        hardlink) rm feedback.env; ln "$root/config" feedback.env ;;
        destination) ln -s "$root/key" "$feedback_key.next" ;;
        mode) chmod 0644 feedback.env ;;
        origin) sed 's/r6-beta/r6-prod/' "$root/config" > feedback.env ;;
        extra) echo 'OTHER=$(touch injected)' >> feedback.env ;;
        key) echo invalid > feedback.pem ;;
        locked) touch "$root/locked" ;;
    esac
    if deploy handoff feedback; then exit 1; fi
    [[ ! -e injected && ! -s $root/calls && ! -e $feedback_env && ! -e $feedback_key ]] || exit 1
    rm -f "$root/locked" "$feedback_key.next" feedback.pem feedback.env
    cp -p "$root/config" feedback.env
    cp -p "$root/key" feedback.pem
done

# A missing or ambiguous ready header and a termination during restart roll back.
for version in disabled duplicate interrupted; do
    echo "$version" > r6-server
    if deploy handoff feedback; then exit 1; fi
    [[ $(grep -c '^restart r6-sync.service' "$root/calls") == 2 ]] || exit 1
    [[ $(cat "$root/proc/123/exe") == version2 && ! -e $feedback_env && ! -e $feedback_key ]] || exit 1
    echo old-config > "$feedback_env"
    echo old-key > "$feedback_key"
    chmod 0600 "$feedback_env" "$feedback_key"
    if deploy handoff feedback; then exit 1; fi
    [[ $(cat "$feedback_env") == old-config && $(cat "$feedback_key") == old-key ]] || exit 1
    [[ $(cat "$root/proc/123/exe") == version2 ]] || exit 1
    echo version2 > r6-server
    deploy
    [[ $(cat "$feedback_env") == old-config && $(cat "$feedback_key") == old-key ]] || exit 1
    rm "$feedback_env" "$feedback_key"
done
echo feedback > r6-server
: > "$root/ownership"
deploy handoff feedback
cmp feedback.env "$feedback_env"
cmp feedback.pem "$feedback_key"
grep -Fxq "root:root $feedback_env.next" "$root/ownership"
grep -Fxq "root:r6-sync $feedback_key.next" "$root/ownership"
python3 -I - "$feedback_env" "$feedback_key" <<'PYTHON'
import os, stat, sys
assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o600
assert stat.S_IMODE(os.stat(sys.argv[2]).st_mode) == 0o640
PYTHON
if grep -Eq '[0-9]{64}|PRIVATE KEY' "$root/log" "$root/out"; then exit 1; fi

# R2 provisioning is explicit. A handoff must preserve credentials and a running replica.
cmp r2/backup.py "$base/r2/backup.py"
cmp r2/r6-r2@.service "$root/etc/systemd/system/r6-r2@.service"
[[ ! -f $root/etc/r6-r2.env && ! -f $root/r6-litestream.service ]] || exit 1
mkdir "$root/var/lib/r6-litestream"
echo preserved > "$root/etc/r6-r2.env"
touch "$root/r6-litestream.service"
deploy
if grep -q 'litestream' "$root/calls"; then exit 1; fi
echo '# upgrade' >> r2/litestream.yml
deploy
grep -q '^try-restart r6-litestream.service r6-r2.timer' "$root/calls"
cmp r2/litestream.yml "$base/r2/litestream.yml"
[[ $(cat "$root/etc/r6-r2.env") == preserved ]] || exit 1
touch "$root/r2-busy"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
rm "$root/r2-busy"
[[ -f $root/r6-sync.service && -f $root/r6-litestream.service ]] || exit 1

mkdir -p "$data/space/assets"
sqlite3 "$data/space/workspace.sqlite" 'CREATE TABLE events(seq); INSERT INTO events VALUES(42);'
echo content > "$data/space/assets/hash"
archive=$("$backup")
[[ -f $root/r6-litestream.service ]] || exit 1
[[ -f $root/r6-sync.service && -f $root/r6-sync.socket && $archive == "$backups"/r6-sync-*.tar.gz ]] || exit 1
mkdir "$root/restore"
/usr/bin/tar -xzf "$archive" -C "$root/restore"
[[ $(sqlite3 "$root/restore/space/workspace.sqlite" 'SELECT seq FROM events;') == 42 ]] || exit 1
cmp "$root/restore/space/assets/hash" "$data/space/assets/hash"

touch "$root/locked"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
rm "$root/locked"
touch "$root/fail_archive"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
[[ -f $root/r6-litestream.service ]] || exit 1
rm "$root/r6-litestream.service"
if "$backup" >> "$root/log" 2>&1; then exit 1; fi
[[ ! -f $root/r6-litestream.service ]] || exit 1
[[ -f $root/r6-sync.service && -f $root/r6-sync.socket && $(find "$backups" -type f | wc -l) -eq 3 ]] || exit 1
echo '동기화 서버 최초 설치, 소켓 인계, 피드백 설정, 실패 복귀, 백업 복구 검사 통과'
