#!/bin/bash
set +x
set -euo pipefail
cd "$(dirname "$0")"
source ./r6-backup

for file in r6-server r6-sync.service token; do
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

binary=/usr/local/bin/r6-server
service=/etc/systemd/system/r6-sync.service
environment=/etc/r6-sync.env
backup=/usr/local/sbin/r6-backup
targets=("$binary" "$service" "$environment" "$backup")
rollback=no

finish_install() {
    local target saved
    if [[ $rollback == yes ]]; then
        echo '설치에 실패해 이전 서버 설정을 복원합니다.' >&2
        systemctl stop "$unit" >&2 || true
        for target in "${targets[@]}"; do
            saved="$previous/${target##*/}"
            if [[ -f $saved ]]; then
                cp -p "$saved" "$target"
            else
                rm -f "$target"
            fi
        done
        systemctl daemon-reload
    fi
    rm -rf "$previous"
    resume_service
}

# Keep credentials off the command line and out of the backup archive.
previous=$(mktemp -d /run/r6-sync-XXXXXXXX)
trap finish_install EXIT
for target in "${targets[@]}"; do
    if [[ -f $target ]]; then cp -p "$target" "$previous/"; fi
done
if [[ -f $service ]]; then stop_service; fi
if [[ -d $data ]]; then archive_data >&2; fi

rollback=yes
install -m 0755 r6-server "$binary"
install -m 0755 r6-backup "$backup"
install -m 0644 r6-sync.service "$service"
{ printf 'R6_SYNC_TOKEN='; cat token; } > "$previous/new.env"
install -m 0600 "$previous/new.env" "$environment"
systemctl daemon-reload
systemctl start "$unit"

# A valid token sees either a published workspace (204) or a missing one (404).
probe=http://127.0.0.1:8787/v1/workspaces/00000000-0000-4000-8000-000000000000/changes
status=$(
    { printf 'Authorization: Bearer '; cat token; } |
        curl -q --silent --show-error --noproxy '*' --head --header @- --output /dev/null \
            --retry 5 --retry-connrefused --retry-delay 1 --max-time 3 --write-out '%{http_code}' "$probe"
)
if [[ $status != 204 && $status != 404 ]]; then
    echo '설치한 서버의 인증 응답을 확인할 수 없습니다.' >&2
    exit 1
fi
systemctl is-active --quiet "$unit"
systemctl enable "$unit"
rollback=no
resume=no
