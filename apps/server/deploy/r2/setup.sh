#!/bin/bash
# Run on the target VM after the first authenticated server deployment.
set +x
set -euo pipefail
if [[ $EUID != 0 || $# != 1 || ! $1 =~ ^(beta|prod)$ || $(uname -m) != x86_64 ]]; then
    echo '사용법: sudo bash /opt/r6/r2/setup.sh beta|prod (Linux amd64)' >&2
    exit 2
fi
exec 9>/run/r6-sync.lock
flock -n 9 || { echo '다른 설치 또는 백업이 진행 중입니다.' >&2; exit 1; }
cd /opt/r6/r2
[[ $(</var/lib/r6-sync/.channel) == "$1" && -s /var/lib/r6-sync/v2/catalog.sqlite ]] ||
    { echo '서버 채널과 카탈로그를 확인하세요.' >&2; exit 1; }
systemctl is-active --quiet r6-sync.service
if ! /usr/bin/python3 -I -c 'import boto3' 2>/dev/null; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y python3-boto3
fi

bash install-litestream.sh /usr/local/bin/r6-litestream
/usr/bin/python3 -I configure.py "$1"
systemctl enable r6-litestream.service
systemctl restart r6-litestream.service
systemctl start r6-r2@check.service
systemctl enable --now r6-r2.timer
echo 'R2 동기화와 임시 복원 검사 통과 · 첨부 백업 타이머 활성화'
