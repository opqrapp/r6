# r6 서버의 R2 백업

[서비스용 R2 원본 저장](r2-attachments.md)과 백업은 서로 다른 버킷과 키를 사용합니다. 분리한 개인 탭 첨부는 백업의 `<prefix>/private-assets/<공간>/<범위>/<해시>`에 저장하고 복원 시에도 일반 첨부 폴더와 분리합니다. 서비스용 R2를 켠 경우에도 이 백업의 원본 송신량이 별도로 발생합니다.

VM에서 [Litestream](../apps/server/deploy/r2/litestream.yml)이 `v2/catalog.sqlite`와 새로 생기는 `v2/<UUID>/workspace.sqlite`를 감시합니다. 첫 복제 후 WAL 변경분을 R2에 비동기로 올립니다. 앱에 저장 성공이 표시된 시점과 원격 반영 시점에는 차이가 있습니다.

카탈로그에는 [워크스페이스와 문서의 공유 권한](collaboration.md)이 들어갑니다. 워크스페이스 DB에는 인용한 원문, 작성자, 멘션과 답글, 각 문서 초대에 해당하는 댓글 순번이 들어갑니다. 수정하거나 삭제한 댓글의 이전 내용도 백업에 남습니다.

[첨부 백업](../apps/server/deploy/r2/assets.py)은 시작 1분 후부터 매 실행이 끝난 뒤 5분 후에 다시 실행됩니다. UUID와 SHA-256으로 정해진 원본만 R2 목록과 비교합니다. 새 파일은 올리기 전에 SHA-256을 검사하고, 원격에 같은 키가 있으면 크기를 대조합니다. 크기가 다르면 실패합니다. 임시 업로드와 링크는 건너뛰며 기존 원격 첨부는 덮어쓰거나 삭제하지 않습니다. 같은 크기의 손상은 복원 검사에서 잡습니다.

| 채널 | 비공개 Standard 버킷 | 해당 버킷 전용 Object Read & Write 토큰 |
|---|---|---|
| beta | `r6-beta-backups` | `r6-beta-backup` |
| prod | `r6-prod-backups` | `r6-prod-backup` |

## 최초 설정

[승인 절차](../AGENTS.md)에 따라 베타와 운영을 따로 진행합니다. 서버 배포에 설치 도구와 systemd 정의가 포함됩니다. 처음에는 자동으로 켜지지 않습니다. 인증 서버가 실행되는 대상 VM의 대화형 터미널에서 다음 명령을 실행합니다. 운영은 인자를 `prod`로 바꿉니다.

```sh
sudo bash /opt/r6/r2/setup.sh beta
```

- [설치기](../apps/server/deploy/r2/setup.sh)는 VM의 채널, 서버와 카탈로그를 확인합니다. Linux amd64, Python 3.11 이상, systemd, curl과 apt가 필요합니다. 배포판의 `python3-boto3`와 SHA-256을 확인한 Litestream 0.5.21을 사용합니다. VM에서 패키지 저장소, GitHub 릴리스와 해당 R2 S3 엔드포인트에 접속할 수 있어야 합니다.
- Cloudflare Account ID, 해당 채널의 **Access Key ID**와 **Secret Access Key**를 차례로 입력합니다. Token Value는 사용하지 않습니다. systemd가 읽는 `/etc/r6-r2.env`는 root 소유, 권한 0600입니다. 앱의 `/etc/r6-sync.env`와 별개로 유지하며 Git, GitHub Actions, 전체 백업에 넣지 않습니다.
- 생성된 `R6_BACKUP_PREFIX` 값은 `r6/<채널>-<VM별 난수>`입니다. VM을 잃어도 식별할 수 있도록 버킷과 함께 기록하세요. 같은 VM에서 재실행하면 기존 설정을 유지합니다. 재발급 시에는 `sudoedit /etc/r6-r2.env`로 두 AWS 키만 교체한 뒤 설정을 다시 실행합니다.
- 설치기는 Litestream을 시작하고 DB와 첨부를 백업한 다음 별도 임시 경로에서 전체 복원을 검증합니다. 검증이 성공하면 첨부 타이머를 켭니다. 검증에는 복원본 전체를 담을 여유 공간이 필요합니다. 실패 시 해당 서비스의 로그를 확인하고 재시도 전에 다시 승인받습니다.

## 상태 점검

```sh
sudo systemctl is-active r6-litestream.service r6-r2.timer
sudo systemctl list-timers r6-r2.timer
sudo journalctl -u r6-litestream -u r6-r2@backup -u r6-r2@check -n 60 --no-pager
```

`sudo systemctl start r6-r2@backup.service`로 즉시 백업하고, `sudo systemctl start r6-r2@check.service`로 백업과 임시 복원 검사를 함께 실행합니다. 두 서비스는 작업을 마치면 종료됩니다. 최근 성공 시각과 새 첨부 수, DB 수를 로그로 확인하세요.

- `<prefix>/v2/` 아래에 각 DB의 상대 경로를 보존합니다. 첨부는 `<prefix>/assets/<UUID>/<SHA-256>`에 저장합니다.
- [백업 도구](../apps/server/deploy/r2/backup.py)는 각 DB에 `sync -wait`를 실행해 원격 트랜잭션 번호를 확인한 뒤 첨부를 전송합니다. 양쪽 모두 성공할 때만 `<prefix>/inventory.json`에 DB별 복원 시점과 문서 작업 순번을 기록합니다. 댓글이 있는 공간의 마지막 댓글 순번은 `comments`에 따로 기록합니다. 로컬에서 참조 중인 원본이 사라졌거나 이전 백업보다 공간·문서·댓글·복제 이력이 줄었다면 이전 목록을 유지하고 실패를 보고합니다. Litestream 장애 중에도 첨부 전송을 시도합니다. 실패한 작업은 다음 주기에 재시도합니다.
- 첨부 백업 주기와 대기 시간만큼 최신 첨부가 빠질 수 있습니다. 전체 DB가 동시에 고정되는 방식은 아닙니다. [Litestream 보존 설정](https://litestream.io/reference/config/)은 L0 변경분 24시간, 스냅샷 48시간입니다. 보존과 압축은 Litestream에 맡기고 R2에서 별도 객체 만료 규칙을 걸지 마세요. 오래된 첨부와 중단된 VM의 경로는 자동 삭제되지 않습니다.
- 공간 간 이동은 출발지에서 삭제한 기록마다 다른 공간에 같은 요청의 도착 기록이 있어야 합니다. 백업 도중 이동으로 두 DB의 시점이 엇갈리면 이전 목록을 유지하고 다음 주기에 재시도합니다. 최신 복제본, 체크포인트, 전체 백업 복원에도 같은 검사를 적용합니다. 출발지에 원본이 남은 복사와 미완료 이동은 허용합니다.
- [기존 전체 백업](sync-environments.md#백업과-복원)은 첨부 작업과 잠금을 공유하고, SQLite 파일을 복사할 때 Litestream도 잠시 정지했다가 이전 상태로 돌립니다. `legacy/`와 전환 이전 파일은 이 전체 백업에만 포함됩니다.

## 별도 경로에 복원

현재 VM의 설정에서 읽을 때 아래 예시를 씁니다. 다른 VM의 복제본을 확인할 때는 그 VM의 버킷·접두사와 키를 담은 별도 root 전용 환경 파일을 지정합니다. 과거 접두사를 실행 중인 Litestream에 연결하지 마세요. 출력은 `r6-sync`가 쓸 수 있고 아직 존재하지 않는 새 경로여야 합니다.

```sh
sudo systemd-run --wait --pipe --collect --uid=r6-sync \
  --property=EnvironmentFile=/etc/r6-r2.env \
  /usr/bin/python3 -I /opt/r6/r2/backup.py restore beta /var/tmp/r6-recovered
```

기본값은 최신 복제본입니다. 새 첨부가 아직 백업되지 않았다면 원본 누락으로 실패합니다. 이 경우 명령 끝에 `--checkpoint`를 붙이면 마지막으로 DB와 첨부가 함께 백업된 시점을 요청합니다. 해당 시점의 변경 이력이 압축·만료되어 정확히 복원할 수 없다면 중단됩니다. 이때는 검증한 전체 백업을 사용하세요.

[복원 도구](../apps/server/deploy/r2/restore.py)는 채널, DB 무결성과 외래 키, 등록된 공간, 문서 작업 순번과 해시, 댓글 순번과 메타데이터, 공유 댓글의 문서와 수정 대상, 첨부 원본을 확인하고 모든 세션과 대기 중인 조직·워크스페이스 초대를 무효화한 후에만 결과를 공개합니다. 등록 후 첫 작업이 없다고 기록된 공간은 DB가 없을 수 있습니다. `comments`가 없는 기존 목록도 읽을 수 있으며, 이 경우 복원된 DB에 있는 댓글의 연속성만 확인할 수 있습니다.

복원본을 서비스에 연결하기 전에는 문서와 워크스페이스별 공유 명단 및 권한을 현재 기록과 대조하세요. 백업 시점 이후 해제한 권한이 복원본에 남아 있을 수 있습니다. [조직 에이전트](../apps/server/README.md#조직-에이전트)를 사용한다면 별도로 보관한 서버 암호화 키와 모델 연결도 확인하세요. 백업 시점에 대기·실행 중이던 작업은 복원본에서 실패로 표시합니다. 요청자가 재시도해야 다시 호출됩니다. 검토를 기다리던 변경안은 복원하지 않습니다. 이미 적용한 본문과 답글은 백업 시점까지의 이력에 포함됩니다.

**실제 데이터 교체는 별도 승인이 필요합니다.** 이관이나 교체 전에는 타이머를 멈추고 실행 중인 백업·검사의 종료를 확인합니다. 설치·전체 백업과 같은 잠금에서 소켓, 서버와 Litestream을 정지하고 현재 데이터와 설정을 보존합니다. 복원본으로 교체할 때는 기존 `/var/lib/r6-litestream` 메타데이터와 `/etc/r6-r2.env`를 별도 보관하고 새 접두사로 다시 설정합니다. 단순 이관이면 같은 접두사를 유지합니다. 서버 재시작 후 재로그인, 마지막 작업·첨부 및 미전송 편집을 대조하고 R2 복원 검사도 다시 실행합니다.
