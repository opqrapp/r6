# r6 워크스페이스 동기화 서버

모든 Google 계정으로 가입할 수 있습니다. 첫 로그인 때 사용자, 개인 조직과 `admin` 멤버십이 함께 생깁니다. 한 사람은 여러 조직에 가입할 수 있고, 각 워크스페이스는 한 조직에만 속합니다. 현재 모든 멤버가 그 조직의 게시된 공간을 읽고 쓸 수 있습니다.

## 실행

Go 1.27을 사용합니다. 개발용 Google Desktop OAuth JSON을 `~/.config/r6/google-oauth-dev.json`에 저장하고 본인만 읽을 수 있게 설정하세요. 원본 체크아웃에서는 `./script/server.sh dev run`으로 서버를 시작합니다. 기본 포트는 8787이고 데이터는 `.build/dev-data`에 저장합니다. 추가 워크트리에서는 [전용 앱과 서버](../../docs/sync-environments.md#추가-워크트리에서-개발할-때)를 함께 실행합니다.

독립 서버를 직접 빌드하려면 저장소 루트에서 실행하세요.

```sh
cd apps/server
go test ./...
go build -o server .
./server -addr 127.0.0.1:8787 -data "$HOME/.r6-sync" -google-oauth "$HOME/.config/r6/google-oauth-dev.json"
```

저장 경로마다 한 프로세스만 실행합니다. 기본 주소는 이 Mac에서만 접근할 수 있습니다. 다른 기기의 접속에는 [베타·운영용 HTTPS와 채널별 Google 설정](../../docs/sync-environments.md)을 사용합니다. 프록시는 인증 헤더와 작업 원문을 그대로 전달하고, 128 MiB 첨부와 20초의 대기 요청을 허용해야 합니다.

## 베타와 운영의 서버 교체

[채널별 배포 절차](../../docs/sync-environments.md#평소-배포)는 `r6-sync.socket`이 소유한 `127.0.0.1:8787`을 사용합니다. `-systemd-socket`은 현재 프로세스에 전달된 리스너 한 개를 확인하고 FD 3에서 연결을 받습니다. `-worktree`와 동시에 쓸 수 없습니다. VM에서는 설치된 서비스를 통해 실행해 `.writer.lock` 잠금을 유지하세요.

종료 신호를 받으면 이미 빈 결과를 확인한 대기 조회는 빈 페이지로 정상 응답합니다. 앱은 동일한 커서로 다음 요청을 보냅니다. 관리용 `R6_PROBE_TOKEN`으로 호출하는 `HEAD /internal/status`의 `X-R6-Transfer-Active` 값이 `1`이면 전송이 진행 중이므로 교체를 보류합니다.

[GitHub Actions 자동 배포](../../docs/sync-environments.md#github-actions-자동-배포)는 베타와 운영에서 각각 서버를 빌드합니다. 운영은 베타에서 검증한 서버 코드와 일치하는 정식 릴리스 태그를 사용합니다. 각 환경은 새로 빌드한 실행 파일로 소켓 인계를 검사한 뒤 그 파일을 배포합니다.

저장소 루트에서 아래 명령으로 실제 VM에 접속하지 않고 검사합니다. 첫 명령은 실제 서버 프로세스 두 개를 차례로 실행합니다. 나머지는 설치 환경과 배포 API를 모사하고 임시 Git 저장소에서 릴리스 대상을 확인합니다.

```sh
./script/test.sh --sync --no-motion
apps/server/deploy/test.sh
uv run --script script/ops/test_ops.py
python3 script/ops/test_promotion.py
```

Litestream 0.5.21 실행 파일 경로를 `LITESTREAM_BIN`에 지정하고 `apps/server/deploy/test.sh`를 실행하면 로컬 파일로 DB 자동 감지, 재시작, 시점 복원까지 검사합니다. 베타 CI는 VM과 같은 버전을 설치해 검사합니다.

## 데이터와 복구

`<저장 경로>/v2/catalog.sqlite`에 계정, 조직, 멤버십, 세션 토큰의 해시와 워크스페이스 등록 정보를 저장합니다. 워크스페이스별 변경 이력과 첨부는 `<저장 경로>/v2/<워크스페이스 UUID>/`에 둡니다. 기존 자료는 [이관 도구](../../docs/sync-environments.md#기존-자료-이관)로 등록하기 전까지 사용자에게 제공하지 않습니다.

- `workspace.sqlite`는 현재 항목과 행, 원본 메타데이터, 최초 상태부터 이어지는 작업 기록을 보관합니다.
- `assets/<SHA-256>`에는 내용을 검증한 원본을 저장합니다. 원본을 올린 뒤 변경을 게시하므로 아직 참조되지 않은 파일이 남을 수 있습니다.

서버는 카탈로그와 워크스페이스를 WAL 모드로 엽니다. [R2 백업](../../docs/r2-backup.md)을 설정하면 Litestream이 SQLite 변경을 비동기 복제하고 별도 타이머가 새 첨부를 올립니다. [전체 백업과 복구 도구](../../docs/sync-environments.md#백업과-복원)는 복사 중 서버와 소켓, Litestream을 정지합니다. 두 복원 방식 모두 복원본의 세션을 비웁니다.

서버와 앱의 SQLite 스키마는 다릅니다. 새 기기는 서버의 첫 작업부터 순서대로 받아 자신의 로컬 저장소를 구성합니다. 서버는 과거 작업과 원본을 자동 정리하지 않습니다. 이름 변경, 이동, 본문 수정 전의 데이터가 이력에 남으므로 백업과 디스크 용량을 관리합니다.

## HTTP 계약

로그인 두 요청 외에는 `Authorization: Bearer <r6 세션 토큰>`이 필요합니다. Google 토큰은 서버에 저장하지 않습니다. 기기 세션의 유효 기간은 30일입니다. 앱은 로그인마다 새로 발급된 기기 세션을 키체인에 보관합니다.

| 메서드와 경로 | 동작 |
| --- | --- |
| `POST /v1/auth/google/start` | 앱이 임시 루프백 주소 `http://127.0.0.1:<포트>/callback`과 PKCE S256 challenge를 `redirectURI`, `codeChallenge`로 전송합니다. 응답은 `attemptID`, `clientID`, `nonce`, `expiresAt`입니다. |
| `POST /v1/auth/google/finish` | 시스템 브라우저에서 로그인한 뒤 앱이 `state`를 확인하고 `attemptID`, `code`, `verifier`를 전송합니다. 서버가 코드를 교환하고 검증하면 `userID`, `sessionToken`, `expiresAt`을 반환합니다. |
| `GET /v1/me` | 내 계정과 개인 조직 ID, 현재 소속 조직 및 역할을 조회합니다. |
| `DELETE /v1/session` | 요청한 기기의 세션만 폐기합니다. |
| `POST /v1/workspaces/default` | 현재 사용자의 개인 조직에서 기본 공간을 찾습니다. 기존 기본 공간이 없으면 등록순으로 첫 게시 공간을 엽니다. 게시된 공간도 없으면 ‘나의 워크스페이스’와 ‘제목 없음’ 문서를 한 번만 만듭니다. 본문과 쿼리는 받지 않습니다. |
| `GET /v1/workspaces` | 소속 조직의 게시된 공간을 조회합니다. `organization`으로 필터링하고 `nextCursor`가 있으면 빈 페이지에서도 `after`로 이어서 조회합니다. |
| `POST /v1/workspaces` | `organizationID`, `name`, `requestID`로 공간을 등록합니다. 같은 계정으로 같은 요청을 반복하면 같은 UUID를 반환합니다. |
| `GET /v1/workspaces/{id}` | 소속 조직, 게시 상태와 현재 사용자의 기존 사본 이관 가능 여부를 확인합니다. |

기본 공간은 서버가 첫 작업까지 기록합니다. 로컬 편집용 워크트리에서는 등록만 하고 앱이 문서를 만듭니다. 기존 파일을 가져올 때는 등록하고 나서 첨부를 올리고 최초 작업을 보냅니다. 첫 작업이 커밋되기 전에는 등록자만 접근합니다. 모든 동기화 경로는 현재 계정의 멤버십을 확인하며, 권한이 없는 공간과 존재하지 않는 공간은 모두 404로 응답합니다.

아래 경로는 `/v1/workspaces/{workspace}` 기준입니다. 워크스페이스와 작업, 항목, 행 ID는 대문자 UUID이고 원본 해시는 SHA-256 소문자 16진수입니다.

| 메서드와 경로 | 동작 |
| --- | --- |
| `HEAD /changes` | 인증 후 작업 본문을 읽지 않고 게시 여부를 확인합니다. 커밋된 작업이 하나라도 있으면 204, 없으면 404를 반환합니다. |
| `POST /changes` | UTF-8 JSON 작업 하나를 적용하고 `{"seq":1}` 형태의 처리 순번을 반환합니다. |
| `GET /changes?after=0&wait=0` | `after` 다음의 작업을 순서대로 돌려줍니다. 새 작업이 없으면 최대 `wait`초 동안 기다립니다. 0~20초를 지정할 수 있습니다. |
| `PUT /assets/{hash}` | 원본 바이트를 올립니다. 내용 해시 검증과 원자적 파일 이동이 끝나면 204를 반환합니다. |
| `HEAD /assets/{hash}`, `GET /assets/{hash}` | 원본 존재와 크기를 확인하거나 바이트를 받습니다. 없는 원본은 404입니다. |

빈 워크스페이스의 최초 작업 예시입니다.

```json
{
  "workspace": "A0000000-0000-4000-8000-000000000001",
  "operation": "A0000000-0000-4000-8000-000000000002",
  "seed": true,
  "changes": [],
  "assets": []
}
```

- 최초 작업은 `seed: true`로 전체 항목을 게시합니다. 이후 작업은 `seed: false`로 바뀐 항목을 하나 이상 보냅니다.
- 항목에는 `id`, `kind`, `name`, `rows`, `removed`가 필요합니다. 생성 후에는 해당 항목을 마지막으로 변경한 작업 UUID를 `base`로 보냅니다. 하위 항목의 `parent`는 상위 폴더 UUID입니다. `file`은 `asset`에 원본 해시를 넣습니다.
- `document`의 `rows`에는 추가·수정된 행의 `id`, 상위 행이 있으면 `parent`, 0부터 시작하는 형제 순번 `position`, `content`를 넣습니다. `removed`는 삭제할 행 ID 목록입니다. 문서 간 이동은 출발 문서부터 두 항목을 한 작업에 넣습니다.
- `assets`는 이 작업에서 참조하는 원본의 `hash`, `size`, `format` 목록입니다. 콘텐츠의 `asset_id`는 원본 해시이고 `file_id`는 현재 파일을 가리키는 항목 UUID입니다. [Swift 전송 타입](../desktop/Sources/Workspace/Sync/SyncProtocol.swift)과 [행 모델](../desktop/Sources/Workspace/WorkspaceTypes.swift)을 참고하세요.
- 서버는 모든 항목의 버전과 트리, 참조를 검증하고 전체 작업과 기록을 한 트랜잭션으로 저장합니다. 응답을 잃으면 최초 요청과 같은 바이트를 같은 작업 ID로 다시 보냅니다. 재전송에는 처음 처리한 순번이 돌아옵니다.
- 조회 결과의 `events` 배열은 각 작업의 `seq`, 요청 원문 문자열 `payload`, 원문의 SHA-256 `digest`를 담습니다. `hasMore`가 참이면 이어서 조회합니다. 수신 커서는 순차 조회한 작업을 로컬에 저장할 때만 갱신합니다.
- 인증 실패는 401, 잘못된 입력은 400, 기존 버전이나 재사용한 작업 ID의 내용 불일치, 없는 원본 참조, 서버보다 앞선 수신 순번은 409입니다. 크기 제한 초과는 413, 호출률·대기 조회 한도 초과는 429, 일시적인 처리 한도 초과는 503, 조직의 공간 수·저장량 또는 디스크 여유 한도 초과는 507입니다.

작업 하나는 최대 64 MiB, 원본 하나는 최대 128 MiB입니다. 한 페이지에 작업 64개와 원문 합계 2 MiB까지 실으며 2 MiB를 넘는 단일 작업은 한 건으로 돌려줍니다. 워크스페이스당 항목 10만 개, 문서당 행 25만 개까지 검증합니다.

조직당 최대 256개 공간과 작업 원문·첨부 합계 10 GiB를 허용합니다. 미게시 공간과 아직 참조되지 않은 원본도 포함합니다. 한 사용자당 동시에 대기할 수 있는 조회는 16개입니다.
