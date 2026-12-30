# Google 로그인과 조직별 워크스페이스 구현 계획

macOS 앱과 Go 동기화 서버 · 설계 기준 커밋 `cc4921e`

개발용 앱·서버와 이관 도구의 동작은 [앱 사용법](../apps/desktop/BloodUI/README.md), [서버 API](../apps/server/README.md), [채널별 운영 절차](sync-environments.md)를 참고한다. 실제 Google 계정으로 브라우저에서 승인하는 과정과 베타·운영 전환은 별도 검증 대상이다.

**첫 목표는 두 Mac 사이의 동기화다.** 새 Mac에서 Google로 로그인해 개인 조직에 워크스페이스를 만들고, 다른 Mac에서 같은 계정으로 로그인해 그 공간을 연다. 다른 계정은 그 공간의 이름도 볼 수 없어야 한다. 두 계정이 같은 조직에 가입하면 그 조직의 공간만 함께 사용할 수 있어야 한다.

## 1. 제품 규칙

| 확정한 규칙 | 사용자가 경험하는 동작 |
|---|---|
| 로그인 필수 | 세션이 없으면 ‘Google로 계속하기’만 제공한다. 단독 `.r6`, 최근 항목, Finder, 창 복원도 로그인 후에 열 수 있다. |
| 모든 Google 계정에 가입 허용 | 초대, 관리자 승인, 이메일 도메인 제한 없이 첫 로그인으로 가입한다. |
| 사용자당 개인 조직 한 개 | 첫 로그인 때 사용자와 개인 조직, 본인의 `admin` 멤버십을 함께 만든다. 다른 기기에서는 같은 조직을 사용한다. |
| 사용자와 조직은 다대다 | 조직을 만든 사람은 `admin`, 관리자가 보낸 초대를 수락한 사람은 `member`다. 단일 문서나 공간을 직접 공유받은 `guest`는 멤버십이 없다. |
| 워크스페이스당 조직 한 개 | 관리자가 조직을 선택해 공간을 만든다. 서버는 등록·이름 변경·휴지통 이동·복원 때 해당 조직의 관리자 권한을 검사한다. |

로그인하면 개인 조직의 기본 공간을 연다. 새 계정의 첫 문서는 ‘스페이서 소개’다. 탐색기에서는 여러 조직과 워크스페이스를 한 트리에서 함께 펼쳐 볼 수 있다. **공간 → ＋**로 만든 새 공간은 처음에는 비어 있다.

[조직 관리](../apps/desktop/README.md#조직과-멤버-관리)에서 관리자는 이메일로 초대하거나 멤버를 내보낼 수 있다. 초대받은 계정은 메일 발송 결과와 관계없이 앱에서 참여하거나 거절할 수 있다. 일반 멤버는 명단을 조회하고 조직에서 나갈 수 있다. 관리자는 휴지통 밖에 공간이 없는 조직만 삭제할 수 있다. 개인 조직의 멤버십 변경과 조직 삭제는 허용하지 않는다. 조직 간 워크스페이스 이동과 소유권 양도는 지원하지 않는다.

일반 멤버는 해당 조직의 모든 게시 공간을 편집한다. [공유하기](collaboration.md)로 문서나 공간 하나만 공유할 수도 있다. 멤버십을 부여하면 그 조직의 개별 공유 권한이 사라지고 탈퇴하거나 내보내도 복구되지 않는다. 보기 전용 계정은 대화를 읽을 수 있고 편집 권한이 있으면 [선택 댓글](collaboration.md#문장에-질문-남기기)도 작성할 수 있다.

## 2. 구현 순서와 완료 기준

0번에서 API 계약을 정하고 개발용 Google 계정으로 로그인 왕복을 시험한다. 실제 Google 설정을 준비하는 동안에도 모의 응답으로 1번부터 개발할 수 있다. 1번을 마치면 2번과 3번을 나눠 진행하고 4번에서 통합한다. 5번과 6번은 복제 자료를 사용해 병행한다. 배포는 7번에서 별도 승인 후 진행한다.

| 순서 | 작업 단위 | 다음 단계로 넘어가는 기준 |
|---|---|---|
| 0 | 개발용 Google OAuth 설정과 브라우저 왕복 검증, API별 성공·오류 응답을 Go·Blood 테스트에 고정 | 서로 다른 두 Google 계정으로 로그인할 수 있고, 취소·재시도·잘못된 응답을 구분한다. |
| 1 | SQLite 카탈로그, 사용자·조직·멤버십, 기기 세션 구현 | 동시 최초 로그인 두 건이 사용자 1명, 개인 조직 1개, 멤버십 1개와 독립 세션 2개를 만든다. 중간 실패 시 일부만 남지 않는다. |
| 2 | Google 코드 교환과 검증, 앱 로그인 창, 세션 복원, 모든 문서 진입점 보호 | 로그인 전에는 새 파일도 기존 창도 열리지 않는다. 로그인 후 개인 조직의 기본 문서를 바로 편집할 수 있다. |
| 3 | 서버의 목록·등록·동기화 권한과 사용량 제한 적용 | 다른 조직의 UUID를 알아도 모든 읽기와 쓰기가 거부된다. 등록 응답이 유실돼도 중복 공간이 생기지 않는다. |
| 4 | 기본 공간 자동 진입, 계정별 사본, 생성·다운로드·로그아웃 구현 | 같은 계정의 두 Mac에서 변경과 첨부가 왕복한다. 한 Mac에서 계정을 바꿔도 초안과 최근 목록이 섞이지 않는다. |
| 5 | 기존 서버 자료와 로컬 v1·v2 변환 도구, 재시도와 복구 구현 | 복제 데이터로 이전·중단·재개·백업 복원을 검증한다. 작업 이력, 첨부, 미전송 편집이 보존된다. |
| 6 | 운영 점검 분리, 공개 접속 준비, 설치기와 CI 전환 | 기존 공용 토큰과 관리용 키로 고객 데이터를 열 수 없고, 설치 실패 시 구버전이 새 자료를 서비스하지 않는다. |
| 7 | 베타에서 신규 가입·조직 격리·실자료 이전·복원 검증 후 운영 전환 | 승인받은 버전과 대상에서만 진행한다. 베타에서 검증한 서버 코드가 운영 후보와 일치한다. |

## 3. 서버 데이터와 API

[서버](../apps/server/main.go)는 요청마다 세션과 조직 멤버십 또는 직접 받은 공유 권한을 확인한다. `v2/catalog.sqlite`가 인증과 소속, 문서별 권한을 관리한다. `v2/<UUID>/`의 [공간별 SQLite](../apps/server/store.go)에는 문서 이벤트와 [댓글 기록](../apps/server/internal/comments/store.go)이 있다. 댓글에는 작성자의 사용자 ID와 표시용 이메일이 포함된다. 서버 경로의 v2와 Mac 패키지 형식의 버전은 독립적이다.

| 테이블 | 주요 열과 제약 |
|---|---|
| `users` | 내부 `id`, `google_sub UNIQUE NOT NULL`, 표시용 이메일. 검증된 Google 발급자의 `sub`로 같은 계정을 찾는다. |
| `organizations` | `id`, `name`, `personal_for_user_id UNIQUE`. 일반 조직은 이 값이 비어 있다. 개인 조직의 기본 선택과 멤버십 변경·삭제 제한에 쓴다. |
| `memberships` | `(user_id, organization_id)` 복합 기본 키. 카탈로그 버전 4부터 `role`은 `admin`과 `member`를 허용한다. |
| `organization_invitations` | 카탈로그 버전 6부터 조직, 초대한 관리자, 이메일, 확인된 수신자, 기한과 메일 발송 상태를 저장한다. 버전 7부터 선택 메시지를 함께 저장한다. |
| `organization_agents` | 카탈로그 버전 5부터 조직별 에이전트의 이름과 설정, 변경할 때마다 교체하는 `revision`, 암호화한 API 토큰을 저장한다. |
| `workspaces` | 서버 발급 `id`, `organization_id NOT NULL`, `name`, 등록자와 요청 ID의 유일 조합. 등록자는 재시도와 최초 게시 확인에 쓴다. |
| `legacy_bindings` | 이관 도구가 확인한 기존 서버·원격 UUID, 대상 공간과 기존 사용자 ID. 이전 Mac 사본을 연결할 때만 사용한다. |
| `sessions` | 토큰 해시, `user_id`, 만료·폐기 시각. 기기별로 독립적으로 폐기한다. |

`apps/server/internal/catalog/`에 버전이 있는 스키마와 트랜잭션을 두고 모든 연결에서 외래 키를 활성화한다. Google 검증을 끝낸 뒤 한 쓰기 트랜잭션에서 사용자 조회를 하고, 처음 본 계정이면 사용자와 개인 조직, 멤버십을 만든다. 같은 트랜잭션에서 기기 세션을 저장한다. 커밋 후에만 세션 원문을 반환한다. 기존 사용자의 조직과 멤버십은 재로그인으로 변경하지 않는다.

### API 계약

| 메서드와 경로 | 입력과 결과 |
|---|---|
| `POST /v1/auth/google/start` | `redirectURI, codeChallenge`를 받고 `attemptID, clientID, nonce, expiresAt`을 돌려준다. |
| `POST /v1/auth/google/finish` | `attemptID, code, verifier`를 검증하고 `userID, sessionToken, expiresAt`을 돌려준다. |
| `GET /v1/me?sharing=1` | `X-R6-Organization-Roles: 1` 헤더로 현재 계정과 개인 조직 ID, 빈 조직을 포함한 조직별 ID·이름·역할을 받는다. 예전 앱에는 [기존 역할만 반환](../apps/server/README.md#http-계약)한다. |
| `POST /v1/organizations`, `DELETE /v1/organizations/{id}` | 조직 생성과 삭제. [조직 관리 API](../apps/server/README.md#조직-관리)에서 권한, 오류와 한도를 확인한다. |
| `GET /v1/organizations/{id}/members`, `DELETE …/members/{userID}` | 명단을 조회하고 고정 계정 ID로 내보내거나 탈퇴한다. |
| `/v1/organizations/{id}/invitations`, `/v1/invitations` | 관리자의 초대와 수신자의 [참여·거절](../apps/server/README.md#조직-관리)을 처리한다. |
| `/v1/workspaces/{workspace}/members`, `…/comments` | 멘션할 참여자와 [선택 댓글](../apps/server/README.md#선택-댓글과-답글)을 조회한다. 댓글 작성자와 작성 시각은 서버가 결정한다. |
| `DELETE /v1/session` | 현재 세션을 폐기한다. 다른 기기는 유지한다. |
| `POST /v1/workspaces/default` | 요청 본문 없이 개인 조직의 기본 공간을 반환한다. 이미 기본 공간이 있으면 그대로 사용하고, 없으면 등록순으로 첫 게시 공간을 찾는다. 게시된 공간도 없을 때만 새 기본 공간과 소개 문서를 만든다. |
| `GET /v1/workspaces` | 소속 조직의 공간별 `id, organizationID, name`과 `nextCursor`를 반환한다. 선택적인 `organization` 필터와 `after` 커서를 지원한다. |
| `GET /v1/workspaces/{id}` | 현재 조직과 게시 여부, 이 세션의 `canMigrateLocalV2`를 반환한다. 게시 전에는 등록자만 조회할 수 있다. 기존 사용자 매핑이 없는 경우 이관 허용값은 거짓이다. |
| `POST /v1/workspaces` | 관리자가 `organizationID, name, requestID`로 등록한다. 서버가 대문자 UUID를 발급한다. 같은 사용자의 동일 요청은 같은 결과를, 같은 키에 다른 내용은 409를 반환한다. |
| `/v1/workspaces/{workspace}/changes`, `…/assets/{hash}` | 현행 [HTTP 계약](../apps/server/README.md#http-계약)과 본문을 유지한다. 각 요청에 계정·조직 검사를 추가한다. |

로그인 두 경로 외의 사용자 API는 `Authorization: Bearer <r6 세션 토큰>`을 요구한다. 세션이 없거나 만료·폐기되면 401, 접근할 수 없는 조직·공간과 없는 대상은 같은 404로 처리한다. 목록 필터, 요청 ID, 사용자 입력 경로는 권한의 근거가 될 수 없다.

### 기본 워크스페이스

[서버](../apps/server/default.go)는 기본 공간 전용 등록 요청 ID와 동일한 초기 작업을 사용해 동시 요청과 재시도에도 ‘내 작업 공간’과 ‘스페이서 소개’ 문서를 한 번만 생성한다. 다른 미게시 공간은 그대로 보존한다. [앱](../apps/desktop/BloodUI/Backend/library_refresh.blood)은 확인된 기본 사본을 다시 열거나 처음 쓰는 기기에 내려받는다. 네트워크가 끊기면 같은 계정의 기본 사본을 찾아 열며 비교용 사본은 제외한다.

### 워크스페이스 등록과 동기화 순서

1. [앱](../apps/desktop/BloodUI/Backend/library_packages.blood)이 로컬 패키지를 만들고 계정별 사본 목록에 조직·이름·등록 요청 ID를 먼저 기록한다. 서버는 재시도 때도 멤버십을 확인하고 공간을 등록한다. 응답이 사라지면 같은 요청으로 재개한다.
2. 앱이 반환된 원격 UUID와 최초 게시 작업을 로컬에 함께 저장한다. [동기화 순서](../apps/desktop/BloodUI/Sync/sync_transfer.blood)에 맞춰 최초 빈 조회 → 첨부 업로드 → 첫 작업 게시로 진행한다. 첫 게시 전에는 소속을 유지한 등록자만 조회·첨부·최초 게시를 할 수 있다.
3. [첫 이벤트 커밋 여부](../apps/server/store.go)를 기준으로 목록에 노출한다. 카탈로그에서 멤버십으로 후보를 제한하고 한 번에 검사할 후보 수도 제한한다. 빈 페이지라도 다음 커서가 있으면 계속 읽는다. 미게시 공간은 다른 기기의 일반 목록에 나타나지 않는다.
4. 미게시 사본을 다시 열 때 로그인한 계정에 연결된 사본의 식별 정보를 읽는다. UUID가 있으면 단건 조회로 등록자와 멤버십을 확인하고, 아직 없으면 저장한 요청 ID로 등록을 재시도한다. 워크트리의 로컬 개발 앱은 사본을 등록하되 본문과 첨부를 전송하지 않는다.
5. [변경 요청](../apps/server/changes.go)과 [첨부 요청](../apps/server/assets.go)은 공통 경로에서 세션 → 공간의 소속 조직 → 멤버십을 확인한 후에만 파일을 열거나 대기를 시작한다. HEAD, 대기 조회, 재전송도 포함한다. 대기 해제 후 응답 전과 긴 업로드 확정 전에 권한을 다시 확인한다.

## 4. Google 로그인과 macOS 앱

### Google과 r6 세션

- dev·beta·prod의 Google 프로젝트와 Desktop OAuth 클라이언트를 분리한다. 외부 가입을 받는 채널은 External 공개 상태, 동의 화면과 홈페이지·개인정보처리방침, 필요한 브랜드 검증을 확인한다. 데스크톱 앱은 `openid email profile`을 요청한다. [Google 운영 준비](https://developers.google.com/identity/protocols/oauth2/production-readiness/policy-compliance)와 [브랜드 설정](https://developers.google.com/identity/protocols/oauth2/production-readiness/brand-verification)을 따른다.
- 서버는 검증한 ID 토큰에 [이름과 사진 주소](https://developers.google.com/identity/openid-connect/openid-connect)가 있으면 로그인 응답의 `googleProfile`에 담는다. 두 값은 계정 식별과 권한 검사에 사용하지 않으며 서버 DB에 저장하지 않는다. 맥앱은 키체인의 해당 세션에 함께 보관한다. 사진은 Google 이미지 호스트에서 앱 인증 정보 없이 내려받아 메모리에만 보관한다. 사진을 표시할 수 없으면 표시 이름의 첫 글자를 쓴다.
- 현재 [데스크톱 빌드](../apps/desktop/BloodUI/build.sh)에 맞춰 [Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app)와 [네이티브 앱 권고](https://www.rfc-editor.org/rfc/rfc8252.html)를 적용한다. 앱이 임시 루프백 포트를 먼저 확보하고 매번 새 `state`와 PKCE S256 값을 만든다. 서버는 허용한 루프백 주소·경로와 포트, challenge, nonce, 만료를 일회용 시도에 연결한다.
- [로그인 처리](../apps/desktop/BloodUI/Account/account_login.blood)는 시스템 브라우저에서 Google 계정을 선택하게 하고, 콜백 경로와 `state`를 확인한 뒤 코드와 verifier를 서버에 보낸다. 성공·취소·시간 초과 시 [루프백 리스너](../apps/desktop/BloodUI/Native/LoginListener.m)를 닫는다. 서버는 verifier와 저장된 challenge가 일치할 때만 시도를 원자적으로 한 번 소비하고 같은 반환 주소로 코드를 교환한다. 응답을 잃으면 새 로그인 시도를 시작한다.
- `apps/server/internal/auth/`에서 검증된 Go OIDC 라이브러리로 서명, 발급자, 해당 채널의 대상 클라이언트, 만료, nonce, `sub`를 검증한다. [Google 계정 식별 규칙](https://developers.google.com/identity/openid-connect/openid-connect)에 따라 이메일 변경으로 사용자가 중복 생성되지 않게 한다. Google 통신은 DB 쓰기 트랜잭션 밖에서 처리하고 발급받은 Google 토큰은 저장하지 않는다.
- 서버는 30일간 유효한 기기별 임의 토큰을 발급한다. 앱은 [세션 데이터](../apps/desktop/BloodUI/Account/account_storage.blood)를 번들·서버·사용자별로 구분해 [macOS 키체인](../apps/desktop/BloodUI/Native/AccountStorage.m)에 보관한다. 만료 시 Google로 다시 인증한다. 세션과 코드, verifier, Google 비밀값은 패키지·로그·최근 목록에 기록하지 않는다. 앱에는 채널별 공개 설정만 제공한다. 코드 교환용 Google JSON은 서버가 런타임에 파일에서 읽는다.

### 모든 진입점에서 세션 확인

[앱 시작](../apps/desktop/BloodUI/Native/App.m), [워크스페이스 열기](../apps/desktop/BloodUI/Backend/library_state.blood), [단독 문서](../apps/desktop/BloodUI/Backend/standalone_service.blood)가 하나의 [계정 세션](../apps/desktop/BloodUI/Account/account_session.blood)을 참조한다. [계정 복원](../apps/desktop/BloodUI/Account/account_jobs.blood) 후 [기본 공간](../apps/desktop/BloodUI/Backend/library_refresh.blood)을 열고 서버와 사용자별로 [사본 목록](../apps/desktop/BloodUI/Backend/library_index.blood)을 관리한다.

| 상황 | 앱 동작 |
|---|---|
| 세션 없음·로그인 취소 | 로그인 창을 유지한다. 기본 패키지 생성, 최근 이름 표시, 새 문서와 열기 메뉴를 막는다. Finder 열기 요청은 로그인 성공 후 한 번 처리하고 취소·계정 변경 시 폐기한다. |
| 직접 열기·창 복원 | [파일 창](../apps/desktop/BloodUI/Native/FileWindow.m)에서 `.r6` 열기와 새 문서도 보호한다. 앱은 등록된 패키지의 로컬 ID와 계정 정보를 읽기 전용으로 확인한 뒤 쓰기 연결을 연다. |
| 정상 재실행 | 키체인 세션으로 `/v1/me`와 `/v1/workspaces/default`를 확인한다. 기본 사본과 이 사본에서 마지막으로 연 문서를 복원한다. |
| 네트워크 단절 | 유효한 세션이 있는 동안 같은 계정에서 이미 접근을 확인한 사본만 편집할 수 있다. 신규 로그인·등록·가져오기는 연결 복구 후 진행한다. 재연결 시 권한부터 확인한다. |
| 세션 만료·401 | [세션과 권한 상태](../apps/desktop/BloodUI/Backend/state.blood)를 확인해 작업을 멈추고 재인증을 안내한다. 접근 권한 오류가 발생하면 화면을 잠그고, 어떤 공간인지 확인되면 거부 목록에도 기록한다. 404를 새 공간 등록으로 해석하지 않는다. |
| 명시적 로그아웃 | 한글 조합 확정과 저장, 첨부 가져오기 상태를 확인한다. 저장 취소·실패 시 전환을 중단한다. 성공하면 작업·다운로드를 취소하고 창과 목록을 닫고 기기 세션과 키체인 항목을 폐기한다. 오프라인이면 이 Mac에서 바로 로그아웃하고 서버 폐기를 확인할 수 없다는 점을 알린다. |

네트워크 단절 중에는 다른 기기에서 바뀐 멤버십을 즉시 알 수 없다. 현재는 세션 만료까지 오프라인 복원을 허용한다. 베타 전에 이 기간을 재검토한다. 서버에서 접근을 거부하면 캐시된 권한으로 돌아가지 않는다. 이 기능은 r6의 문서 표시와 서버 접근을 제어한다. 디스크에 있는 기존 일반 파일의 암호화는 범위에 포함하지 않는다.

계정 전환은 로그아웃 후 새 로그인으로 처리한다. [비동기 요청](../apps/desktop/BloodUI/Backend/workers.blood)은 작업 번호로 구분한다. 사본을 내려받을 때는 임시 경로에 저장하고 [최종 위치로 옮기기 직전](../apps/desktop/BloodUI/Backend/library_packages.blood)에 취소 여부와 경로를 다시 검사한다. 문서 저장과 동기화도 사본 ID와 서버 연결을 확인한다.

### 워크스페이스와 사본

- [기본 공간을 자동으로 열고](../apps/desktop/BloodUI/Backend/library_refresh.blood) [파일 메뉴](../apps/desktop/BloodUI/Native/Menu.m)에서 동기화를 일시 정지하거나 재개한다. [동기화 요청](../apps/desktop/BloodUI/Sync/sync_endpoint.blood)은 세션의 서버와 사본에 기록된 서버가 같은지 확인한다. [네이티브 HTTP 처리](../apps/desktop/BloodUI/Native/Backend/AccountHTTP.m)는 리다이렉트를 거부하고 응답 크기를 제한한다.
- [계정 연결 형식 6](../apps/desktop/BloodUI/Storage/binding.blood)은 서버·사용자·조직·원격 UUID와 로컬 편집 전용 여부를 기록한다. 사본마다 로컬 ID와 패키지 위치를 확인한다. 다른 관리자가 이전 계정의 초안을 전송할 수 없다. 로그아웃하거나 권한을 잃어도 [전송 대기열](../apps/desktop/BloodUI/Sync/sync_outbox.blood)은 패키지에 남는다.
- 이전에 내려받은 사본이 있으면 재사용한다. 기본 사본이 없으면 임시 위치에 내려받아 검증 후 이동한다. [사본 다시 열기 검사](../apps/desktop/BloodUI/Tests/Integration/library_reopen.blood)는 같은 원격 ID를 가진 기본 사본과 복구 사본을 구분하고 등록되지 않은 경로와 다른 계정을 거부하는지 확인한다.

## 5. 기존 자료를 보존하는 방법

| 자료 | 이전 절차 |
|---|---|
| 서버의 기존 UUID 폴더 | 기존 자료를 격리 보관한다. 확인된 사용자가 먼저 로그인해 개인 조직을 만든 뒤 운영자가 승인한 채널·UUID·대상 조직·표시명·기존 사용자 매핑에 따라 이관한다. 미확인 자료와 시험 공간은 격리한다. |
| Mac의 계정 정보 없는 동기화 사본 v2·v5 | `sync_state`에 서버와 원격 UUID가 있어도 앱은 해당 사본을 현재 계정에 자동 연결하지 않는다. 서버의 `canMigrateLocalV2`만으로 소유자를 바꾸지 않는다. 기존 커서와 미전송 원문은 원본에 남는다. |
| Mac의 미연결 패키지 v1·v4 | 등록된 계정 사본과 구분해 원본을 보존한다. [패키지의 순서 키 변환](../apps/desktop/BloodUI/Storage/rank_migration_tests.blood)과 조직 워크스페이스 등록은 별도 작업이다. |
| 단독 `.r6` 파일 | 로그인 후 기존 파일을 열고 저장한다. 사용자가 조직 공간으로 가져올 때만 업로드한다. |

이관용 명령은 서버 로컬에서 예상 변경을 먼저 출력한다. 동일 매핑의 재실행은 무해해야 하고 다른 조직·누락·중복은 중단한다. 이벤트 순번과 원문·digest, 첨부 해시, 행 수를 대조한 뒤 카탈로그에 공개한다. 최초 로그인 순서, 예전 공용 토큰, UUID 보유만으로는 어떤 자료도 배정하지 않는다. 최초 게시가 끝나지 않은 v2는 별도 복구 대상으로 보존한다.

## 6. 개발 환경과 공개 전환

### 개발과 자동 검사

[워크트리 모드](../apps/desktop/BloodUI/Backend/host.blood)에 따라 [서버 실행기](../apps/desktop/BloodUI/Native/Backend/Helper.m)가 전용 서버를 시작한다. 추가 워크트리의 기본 개발 앱은 저장된 Google 계정이 없으면 독립 루프백 Go 서버에서 전용 개발 계정의 세션을 발급받는다. 이 계정의 개인 조직과 자료는 Google 계정과 분리한다. 기본 모드는 개발용 공간 등록·본인 등록 확인·로컬 편집을 허용하되 전송 대기열은 만들지 않는다. `--with-sync`에서는 Google 로그인 후 변경·첨부 왕복까지 켠다. 실행별 보조 난수는 해당 프로세스 확인에만 쓴다.

- [서버 시작](../apps/server/worktree.go)은 폴더 잠금 → 포트 확정 → 카탈로그 초기화 → 준비 주소 출력 순서를 지킨다. 기존 포트·자료의 분리를 유지한다.
- [빌드와 종료](../script/build_and_run.sh), [워크트리 검사](../Tests/WorktreeDev), [기본 검사](../script/test.sh), [데스크톱 CI](../.github/workflows/desktop-release.yml)에서 두 모드의 서버 빌드·기동·종료와 Go 준비를 갱신한다.
- 자동 검사에서만 가짜 Google 응답, 시계, 키체인 또는 전용 임시 세션을 주입한다. 배포 앱·서버에는 인증 우회 옵션을 넣지 않는다. 개발용 OAuth 설정이 없으면 로그인 준비 방법을 안내한다.

### 공개 가입과 운영

1. 전환 전의 비공개 VM은 앱 접속에 VM 키와 공용 동기화 토큰을 요구한다. [exe.dev 프록시](https://exe.dev/docs/proxy)의 기존 채널 주소에 공개 HTTPS를 제공하는 안을 먼저 검증한다. 일반 앱에서 VM 키를 제거하고, 인증 헤더 전달·64 MiB 작업·128 MiB 첨부·20초 대기 요청을 실제 베타 경로에서 확인한다. 충족하지 못하면 공개를 중단하고 비공개 원본 앞에 게이트웨이를 두는 대안을 검토한다.
2. 로그인 시도 수와 유효 시간, 호출률, 사용자별 대기 조회 수, 조직별 공간 수와 보관량, 서버 디스크 여유 한도를 둔다. 미게시·업로드 중인 파일과 작업 이력도 계산한다. 제한을 넘으면 재시도 가능한 429와 저장량 한도 오류를 구분해 안내한다. 용량을 초과해도 로컬 초안을 지우지 않는다.
3. [설치기](../apps/server/deploy/install.sh)와 [운영 도구](../script/ops/)의 임의 워크스페이스 HEAD·대기 검사를 관리 전용 상태·전송 중 여부·대기 검사로 교체한다. 점검 키로 사용자 API를 호출할 수 없게 한다. 일반 사용자 응답에서는 전역 전송 표시를 제거한다. VM 이름·태그·포트·예상 공개 상태를 검사하고, 일반 배포가 공개 상태를 임의로 바꾸지 않게 한다. 두 서버 워크플로와 승격 검사, 일일 백업도 함께 바꾼다.
4. 최초 전환은 외부 접근을 닫고 [백업과 설치의 공통 잠금](../apps/server/deploy/r6-backup) 안에서 쓰기와 소켓을 멈춘 뒤 백업·복원 검증·기존 폴더 격리·새 카탈로그 준비를 진행한다. 중간에 기존 서비스가 자동 재개되지 않아야 한다. 전체 공간에 접근하던 공용 토큰을 폐기하고 인증 지원 버전 사이에서만 자동 복귀한다. 복원 시 세션과 로그인 시도는 모두 무효화한다.
5. 비공개 상태에서 새 인증과 운영 점검을 확인한 후 승인된 채널의 접속을 연다. 기존 사용자가 새 앱에서 로그인하면 확인된 매핑을 적용하고 Mac 사본을 재연결한다. 구버전 앱에는 업데이트가 필요함을 사전 안내한다. 이전 실패 시 공개를 중단하고 백업과 새로 쓴 데이터를 모두 보존한다.
6. [배포 승인 절차](../AGENTS.md)에 따라 전환 직전 환경, SHA·태그, 작업, 영향을 알린다. 베타 배포와 운영 배포, 대상 변경·재시도·수동 복귀는 각각 승인을 받는다. 운영은 안내 후 사용자가 새 메시지로 `shipit`만 입력해야 진행한다. 원격 main 푸시·PR 병합도 자동 배포 여부를 먼저 확인한다.

## 7. 검증 계획

A와 B는 각자 개인 조직을 관리하고 공통 조직에는 A가 관리자, B가 일반 멤버로 참여한다. C는 자신의 개인 조직에만 속한다. A는 Mac 두 대를 사용하고, 첫 번째 Mac에서 B로 계정을 전환한다.

| 검사 | 통과 기준 |
|---|---|
| 신규 가입과 복원 | A의 두 기기 동시 첫 로그인, 이메일 변경, 중간 실패와 재시도에도 개인 조직은 하나다. 테스트 사용자로 미리 등록하지 않은 Google 계정도 가입한다. |
| 잘못된 로그인 | 잘못된 콜백·state·verifier, 재사용·만료된 시도, 서명·발급자·대상·nonce 불일치, 다른 채널 토큰으로 가입 또는 세션 발급이 일어나지 않는다. |
| 조직별 격리 | A와 B는 공통 조직만 공유한다. C는 공통 공간의 이름·변경·첨부 크기도 알 수 없다. 직접 UUID 요청, HEAD, 조회·게시, 업로드·다운로드, 대기 중 권한 회수를 모두 검사한다. |
| 조직 관리 | B는 공통 공간을 편집할 수 있지만 조직과 공간을 관리할 수 없다. B가 나가거나 A가 B를 내보내면 조직에서 부여한 권한과 기존 개별 공유가 모두 사라진다. 개인 조직과 활성 공간이 남은 조직은 삭제할 수 없다. |
| 앱 진입과 전환 | Finder, 최근 메뉴, 재열기, 자동 복구, 새 문서에서 로그인 전 노출이 없다. 저장 취소 시 전환하지 않는다. 늦은 응답, 파일 복사, 오프라인 편집, 세션 만료 뒤에도 B에게 A의 초안이 보이거나 전송되지 않는다. |
| 등록과 복구 | 등록 응답 유실, 첨부 전송 후 종료, 최초 게시 중 재시작, 미게시 공간만 있는 페이지를 재현한다. 같은 UUID로 복구되고 목록에 중복·누락이 없다. |
| 이관과 운영 | 같은 조직의 B도 A의 v2 사본을 재연결할 수 없다. 백업 복원 전후 카탈로그 외래 키·이벤트·첨부가 일치하며 이전 세션은 거부된다. 용량 경합, 재시작, 설치 실패, 구버전 복귀 차단까지 검증한다. |

**회귀 검사**에는 다음 명령을 사용한다. 환경변수가 필요한 경우 [저장소 지침](../AGENTS.md)에 맞게 현재 워크트리에서 fnox를 적용한다. 자동 테스트에는 실제 계정과 운영 비밀값을 사용하지 않는다.

- 서버는 `(cd apps/server && go test -race ./...)`, 앱은 `./script/test.sh --no-ui`로 검사한다. [계정 복원](../apps/desktop/BloodUI/Tests/Integration/account_login_checks.blood), [공간 생성과 전환](../apps/desktop/BloodUI/Tests/Integration/workspace_roundtrip.blood), [동기화 왕복](../apps/desktop/BloodUI/Tests/Integration/sync_roundtrip.blood)은 격리된 자료로 검증한다. 네이티브 UI 검증은 [저장소 지침](../AGENTS.md)에 따라 해당하는 경우에만 실행한다.
- 설치와 복원은 `apps/server/deploy/test.sh`, `uv run --script script/ops/test_ops.py`, `python3 script/ops/test_promotion.py`로 검사한다. [소켓 인계 검사](../apps/server/deploy/test-handoff.py)에는 배포용 바이너리와 격리된 시험 카탈로그를 쓴다.
- 수동 검증은 추가 워크트리에서 `./script/build_and_run.sh`와 `./script/build_and_run.sh --with-sync`로 두 개발 앱을 열어 진행한다. 실제 로그인, 재실행, 한글 조합 중 로그아웃, Finder 열기, 두 계정 전환을 확인한다.
- 배포 전에 [앱 안내](../apps/desktop/README.md), [서버 안내](../apps/server/README.md), [저장 형식](workspace-storage.md), [운영 절차](sync-environments.md), [루트 안내](../README.md)를 갱신한다.

### 공개 전 확인할 사항

- 개발용 Google 프로젝트에서 브라우저 왕복을 검증하고 채널별 공개 설정을 확인한다.
- 베타에서 세션·오프라인 기한과 조직별 저장 한도를 정하고 공개 경로의 전송 한도를 확인한다.
- 채널별 기존 자료의 귀속 매핑과 구버전 앱의 업데이트 안내를 준비한다.
