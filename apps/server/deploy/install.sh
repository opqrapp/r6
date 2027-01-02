#!/bin/bash
set +x
set -euo pipefail
cd "$(dirname "$0")"
source ./r6-backup

if [[ ! ${1-} =~ ^(beta|prod)$ || ! ${2-} =~ ^(transition|handoff)$ ]] ||
   [[ $# != 2 && ! ( $# == 3 && $2 == handoff && $3 == feedback ) ]]; then
    echo "usage: install.sh beta|prod transition|handoff [feedback]" >&2
    exit 2
fi
channel=$1
mode=$2
requested=${3-}
for file in r6-server r6-sync.service r6-sync.socket r6-data token /etc/r6-google-oauth.json; do
    [[ -f $file && ! -L $file && -s $file ]] || { echo "$file 파일을 확인하세요." >&2; exit 1; }
done
if ! IFS= read -r secret < token || [[ ! $secret =~ ^[0-9a-fA-F]{64}$ || $(wc -c < token) -ne 65 ]]; then
    echo '점검 토큰 형식이 올바르지 않습니다.' >&2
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
data_tool=/usr/local/sbin/r6-data
targets=("$service" "$socket" "$environment" "$backup" "$data_tool")
r2_targets=("$base/r2/"{assets.py,backup.py,configure.py,restore.py,setup.sh,install-litestream.sh,litestream.yml}
            /etc/systemd/system/{r6-litestream.service,r6-r2@.service,r6-r2.timer})
targets+=("${r2_targets[@]}")
feedback_env=/etc/r6-feedback.env
feedback_key=/etc/r6-feedback-github.pem
if [[ $requested == feedback ]]; then
    targets+=("$feedback_env" "$feedback_key")
fi
for target in "${r2_targets[@]}"; do
    file=r2/${target##*/}
    [[ -f $file && ! -L $file && -s $file ]] || { echo "$file 파일을 확인하세요." >&2; exit 1; }
done
r2_changed=no
rollback=no

# Replace each file or symlink by rename on its own filesystem.
replace_file() {
    if ! cmp -s "$1" "$2"; then
        install -m "$3" "$1" "$2.next"
        mv -Tf "$2.next" "$2"
    fi
}

# Validate the exact bytes we will install. Never evaluate the staged environment.
prepare_feedback() {
    python3 -I - "$channel" "$previous" "$feedback_env" "$feedback_key" <<'PYTHON'
import os
from pathlib import Path
import re
import stat
import sys

channel, scratch, env, key = sys.argv[1:]
invalid = "피드백 설정 파일을 확인하세요."

def read_private(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        raise SystemExit(invalid) from None
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
                or stat.S_IMODE(info.st_mode) != 0o600):
            raise SystemExit(invalid)
        value = stream.read(32769)
        if not value or len(value) > 32768:
            raise SystemExit(invalid)
        return value

for path in (env, key):
    if os.path.lexists(path + ".next"):
        raise SystemExit(invalid)
    if os.path.lexists(path):
        info = os.lstat(path)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise SystemExit(invalid)

config = read_private("feedback.env")
pem = read_private("feedback.pem")
lines = config.removesuffix(b"\n").split(b"\n")
fields = dict(line.partition(b"=")[::2] for line in lines)
if len(lines) != 5 or len(fields) != 5:
    raise SystemExit(invalid)
for field in (b"R6_FEEDBACK_GITHUB_APP_ID", b"R6_FEEDBACK_GITHUB_INSTALLATION_ID"):
    value = fields.get(field, b"")
    if not re.fullmatch(rb"[1-9][0-9]{0,18}", value) or int(value) >= 2**63:
        raise SystemExit(invalid)
if (fields.get(b"R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE") != b"/etc/r6-feedback-github.pem"
        or fields.get(b"R6_FEEDBACK_ORIGIN") != f"https://r6-{channel}.exe.xyz".encode()
        or not re.fullmatch(rb"[0-9a-f]{64}", fields.get(b"R6_FEEDBACK_REVIEW_TOKEN", b""))):
    raise SystemExit(invalid)
if not re.fullmatch(rb"-----BEGIN ((?:RSA )?PRIVATE KEY)-----\r?\n"
                    rb"[a-zA-Z0-9+/=\r\n]+-----END \1-----\r?\n?", pem):
    raise SystemExit(invalid)
Path(scratch, "feedback.env").write_bytes(config)
Path(scratch, "feedback.pem").write_bytes(pem)
PYTHON
    if ! openssl rsa -in "$previous/feedback.pem" -passin pass: -check -noout >/dev/null 2>&1; then
        echo '피드백 개인 키를 확인하세요.' >&2
        exit 1
    fi
}

link_release() {
    ln -sfn "$1" "$base/.next"
    mv -Tf "$base/.next" "$base/$2"
}

refresh_r2() {
    if [[ $r2_changed == yes && -f /etc/r6-r2.env ]]; then
        systemctl try-restart r6-litestream.service r6-r2.timer
    fi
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
    [[ $line =~ ^R6_PROBE_TOKEN=[0-9a-fA-F]{64}$ ]] || return 1
    status=$(
        printf 'Authorization: Bearer %s\n' "${line#*=}" |
            curl -q "$@" --silent --show-error --noproxy '*' --head --header @- --output /dev/null \
                --dump-header "$previous/headers" --max-time 3 --write-out '%{http_code}' \
                http://127.0.0.1:8787/internal/status
    ) || return 1
    [[ $status == 204 ]]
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
    if [[ ${2-} == feedback ]] && ! awk '
        tolower($1) == "x-r6-feedback:" {
            count++
            if (NF == 2 && $2 ~ /^ready\r?$/) ready++
        }
        END { exit !(count == 1 && ready == 1) }
    ' "$previous/headers"; then
        echo '새 서버의 피드백 설정을 확인할 수 없습니다.' >&2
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
    if [[ $mode == transition ]]; then
        echo '전환 실패로 서비스를 중지합니다. 이전 서버를 재개하지 않습니다.' >&2
        systemctl stop "$socket_unit" "$unit"
        return
    fi
    echo '설치에 실패해 직전 인증 서버를 복원합니다.' >&2
    link_release "$old" current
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
    refresh_r2
    systemctl reset-failed "$unit" || true
    systemctl restart "$unit"
    verify "$old/r6-server"
}

finish_install() (
    trap 'rm -rf "$previous"' EXIT
    if [[ $rollback == yes ]]; then restore >&2; fi
)

previous=$(mktemp -d /run/r6-sync-XXXXXXXX)
trap 'trap "" HUP INT TERM; finish_install' EXIT
trap 'exit 1' HUP INT TERM
if [[ $requested == feedback ]]; then prepare_feedback; fi
for target in "${targets[@]}"; do
    if [[ -f $target ]]; then cp -p "$target" "$previous/"; fi
done
{ printf 'R6_PROBE_TOKEN='; cat token; } > "$previous/new.env"

hash=$(sha256sum r6-server)
release=$base/releases/${hash%% *}
install -d -m 0755 "$base" "$base/releases" "$release"
if [[ -f $release/r6-server ]]; then
    cmp r6-server "$release/r6-server" >&2
else
    replace_file r6-server "$release/r6-server" 0755
fi

if [[ $mode == transition ]]; then
    # Hold the backup/install lock across the final snapshot, quarantine and first start.
    if [[ -f $environment ]] && grep -q '^R6_PROBE_TOKEN=' "$environment" &&
       systemctl is-active --quiet "$unit"; then
        echo '이미 인증 서버가 실행 중입니다. 일반 배포를 사용하세요.' >&2
        exit 1
    fi
    if [[ -L $data || -L $data/.writer.lock || -L $data/.channel || -L $data/legacy ]]; then
        echo '서버 데이터 경로에 링크가 있습니다.' >&2
        exit 1
    fi
    if [[ -f $socket ]]; then systemctl disable "$socket_unit" >&2; fi
    if [[ -f $service ]]; then systemctl disable "$unit" >&2; fi
    stop_service
    mkdir -p "$data"
    touch "$data/.writer.lock"
    archive=$(archive_data)
    echo "전환 전 백업 $archive" >&2
    python3 -I ./r6-data "$channel" "$data" prepare "$archive"
    chown r6-sync:r6-sync "$data" "$data/.writer.lock" "$data/legacy" "$data/.channel"
else
    # Never point a multi-user server at a previous single-token release on rollback.
    if [[ ! -f $data/.channel || $(<"$data/.channel") != "$channel" ||
          ! -f $environment || ! -L $base/current || ! -x $base/current/r6-server || ! -f $socket ]] ||
        ! systemctl is-active --quiet "$socket_unit" || ! systemctl is-active --quiet "$unit"; then
        echo '이 채널의 인증 서버와 소켓 상태를 확인할 수 없어 배포를 보류합니다.' >&2
        exit 75
    fi
    old=$(readlink "$base/current")
    if ! running "$old/r6-server" || ! idle; then
        echo '진행 중인 전송이 있거나 상태를 확인할 수 없어 배포를 보류합니다.' >&2
        exit 75
    fi
    if [[ $old != "$release" ]]; then link_release "$old" previous; fi
fi

rollback=yes
replace_file r6-data "$data_tool" 0755
replace_file r6-backup "$backup" 0755
install -d -m 0755 "$base/r2"
for target in "${r2_targets[@]}"; do
    file=r2/${target##*/}
    if ! cmp -s "$file" "$target"; then
        replace_file "$file" "$target" 0644
        r2_changed=yes
    fi
done
if [[ $r2_changed == yes ]] || ! cmp -s r6-sync.service "$service" || ! cmp -s r6-sync.socket "$socket"; then
    replace_file r6-sync.service "$service" 0644
    replace_file r6-sync.socket "$socket" 0644
    systemctl daemon-reload >&2
fi
replace_file "$previous/new.env" "$environment" 0600
if [[ $requested == feedback ]]; then
    install -m 0600 "$previous/feedback.env" "$feedback_env.next"
    install -m 0640 "$previous/feedback.pem" "$feedback_key.next"
    chown root:root "$feedback_env.next"
    chown root:r6-sync "$feedback_key.next"
    mv -Tf "$feedback_key.next" "$feedback_key"
    mv -Tf "$feedback_env.next" "$feedback_env"
fi
link_release "$release" current
if [[ $mode == transition ]]; then
    systemctl start "$socket_unit" "$unit" >&2
else
    systemctl restart "$unit" >&2
fi
systemctl is-active --quiet "$socket_unit"
verify "$release/r6-server" "$requested"
refresh_r2
if [[ $mode == transition ]]; then systemctl enable "$socket_unit" "$unit" >&2; fi
rollback=no
prune_releases
printf 'installed %s\n' "$mode"
