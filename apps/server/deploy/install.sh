#!/bin/bash
set +x
set -euo pipefail
cd "$(dirname "$0")"
source ./r6-backup

for file in r6-server r6-sync.service r6-sync.socket token; do
    [[ -f $file && ! -L $file && -s $file ]] || { echo "$file 파일을 확인하세요." >&2; exit 1; }
done
if ! IFS= read -r secret < token || [[ ! $secret =~ ^[0-9a-fA-F]{64}$ || $(wc -c < token) -ne 65 ]]; then
    echo '동기화 토큰 형식이 올바르지 않습니다.' >&2
    exit 1
fi
unset secret

lock_service
if ! id -u r6-sync >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home --home-dir "$data" --shell /usr/sbin/nologin r6-sync
fi

base=/opt/r6
socket_unit=r6-sync.socket
service=/etc/systemd/system/$unit
socket=/etc/systemd/system/$socket_unit
environment=/etc/r6-sync.env
backup=/usr/local/sbin/r6-backup
targets=("$service" "$socket" "$environment" "$backup")
mode=bootstrap
was_active=no
rollback=no

# Replace each file or symlink by rename on its own filesystem.
replace_file() {
    if ! cmp -s "$1" "$2"; then
        install -m "$3" "$1" "$2.next"
        mv -Tf "$2.next" "$2"
    fi
}

link_release() {
    ln -sfn "$1" "$base/.next"
    mv -Tf "$base/.next" "$base/$2"
}

# Only installed executables in digest directories belong to this installer.
prune_releases() {
    local path
    for path in "$base"/releases/*; do
        [[ -d $path && ! -L $path && ${path##*/} =~ ^[0-9a-f]{64}$ ]] || continue
        [[ $path -ef $base/current || $path -ef $base/previous ]] && continue
        [[ -f $path/r6-server && ! -L $path/r6-server ]] || continue
        if ! rm "$path/r6-server" || ! rmdir "$path"; then
            echo "이전 서버 파일 정리를 확인하세요. $path" >&2
        fi
    done
}

# Read the installed credential, including when the candidate will rotate it.
probe() {
    local line status
    IFS= read -r line < "$environment" || return 1
    [[ $line =~ ^R6_SYNC_TOKEN=[0-9a-fA-F]{64}$ ]] || return 1
    status=$(
        printf 'Authorization: Bearer %s\n' "${line#*=}" |
            curl -q "$@" --silent --show-error --noproxy '*' --head --header @- --output /dev/null \
                --dump-header "$previous/headers" --max-time 3 --write-out '%{http_code}' \
                http://127.0.0.1:8787/v1/workspaces/00000000-0000-4000-8000-000000000000/changes
    ) || return 1
    [[ $status == 204 || $status == 404 ]]
}

idle() {
    probe && awk '
        tolower($1) == "x-r6-transfer-active:" {
            count++
            if (NF == 2 && $2 ~ /^0\r?$/) idle++
        }
        END { exit !(count == 1 && idle == 1) }
    ' "$previous/headers"
}

running() {
    local pid
    pid=$(systemctl show "$unit" -p MainPID --value) || return 1
    [[ $pid =~ ^[1-9][0-9]*$ && $(readlink "/proc/$pid/exe") == "$1" ]]
}

verify() {
    # Limit retries so a crashing candidate cannot exhaust systemd's start limit
    # and take the listener down before we can restore the previous executable.
    if ! probe --retry 2 --retry-connrefused --retry-delay 1 --retry-max-time 2; then
        echo '서버의 인증 응답을 확인할 수 없습니다.' >&2
        return 1
    fi
    systemctl is-active --quiet "$unit"
    if ! running "$1"; then
        echo '실행 중인 서버가 설치한 버전과 다릅니다.' >&2
        return 1
    fi
}

restore() {
    local target saved
    echo '설치에 실패해 이전 서버 설정을 복원합니다.' >&2
    if [[ $mode == bootstrap ]]; then
        systemctl stop "$socket_unit" "$unit" || true
        rm -f "$base/current"
    else
        link_release "$old" current
    fi
    for target in "${targets[@]}"; do
        saved="$previous/${target##*/}"
        rm -f "$target.next"
        if [[ -f $saved ]]; then
            cp -p "$saved" "$target.next"
            mv -Tf "$target.next" "$target"
        else
            rm -f "$target"
        fi
    done
    systemctl daemon-reload
    if [[ $was_active == yes ]]; then
        # A cleanly stopped legacy unit may have been unloaded by daemon-reload.
        systemctl reset-failed "$unit" || true
        systemctl restart "$unit"
        verify "$old/r6-server"
    fi
}

finish_install() (
    trap 'rm -rf "$previous"' EXIT
    if [[ $rollback == yes ]]; then restore >&2; fi
)

previous=$(mktemp -d /run/r6-sync-XXXXXXXX)
trap finish_install EXIT
for target in "${targets[@]}"; do
    if [[ -f $target ]]; then cp -p "$target" "$previous/"; fi
done
{ printf 'R6_SYNC_TOKEN='; cat token; } > "$previous/new.env"

hash=$(sha256sum r6-server)
release=$base/releases/${hash%% *}
install -d -m 0755 "$base" "$base/releases" "$release"
if [[ -f $release/r6-server ]]; then
    cmp r6-server "$release/r6-server" >&2
else
    replace_file r6-server "$release/r6-server" 0755
fi

if systemctl is-active --quiet "$unit"; then was_active=yes; fi
if [[ -f $socket || -L $base/current ]]; then
    mode=handoff
    if [[ $was_active != yes || ! -L $base/current || ! -x $base/current/r6-server || ! -f $socket ]] ||
        ! systemctl is-active --quiet "$socket_unit"; then
        echo '기존 서버와 소켓 상태를 확인할 수 없어 배포를 보류합니다.' >&2
        exit 75
    fi
    old=$(readlink "$base/current")
    if ! running "$old/r6-server" || ! idle; then
        echo '진행 중인 전송이 있거나 상태를 확인할 수 없어 배포를 보류합니다.' >&2
        exit 75
    fi
    if [[ $old != "$release" ]]; then link_release "$old" previous; fi
else
    old=/usr/local/bin
fi

rollback=yes
if [[ $mode == bootstrap && $was_active == yes ]]; then systemctl stop "$unit" >&2; fi
replace_file r6-backup "$backup" 0755
if ! cmp -s r6-sync.service "$service" || ! cmp -s r6-sync.socket "$socket"; then
    replace_file r6-sync.service "$service" 0644
    replace_file r6-sync.socket "$socket" 0644
    systemctl daemon-reload >&2
fi
replace_file "$previous/new.env" "$environment" 0600
link_release "$release" current
if [[ $mode == bootstrap ]]; then
    systemctl start "$socket_unit" "$unit" >&2
else
    systemctl restart "$unit" >&2
fi
systemctl is-active --quiet "$socket_unit"
verify "$release/r6-server"
if [[ $mode == bootstrap ]]; then systemctl enable "$socket_unit" "$unit" >&2; fi
rollback=no
prune_releases
printf 'installed %s\n' "$mode"
