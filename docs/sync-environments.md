# 닷빔 동기화 환경

| 앱과 서버 | 번들 ID | 데이터 | 접속 주소 |
| --- | --- | --- | --- |
| 원본 dev | `com.opqrapp.r6.dev` | 로컬 테스트 | `http://127.0.0.1:8787` |
| 워크트리 dev | `com.opqrapp.r6.dev.<UUID>` | 워크트리별 로컬 편집 | 전용 루프백 주소에서 로그인·조직 관리·공간 등록 허용 |
| 워크트리 dev 동기화 | `com.opqrapp.r6.dev.<UUID>.sync` | 동기화 실험 | 전용 루프백 주소 |
| 닷빔 · 운영 서버 (기본) | `com.opqrapp.r6.prod` | 개인 실사용 | `https://r6-prod.exe.xyz` |
| 닷빔 · 베타 서버 | `com.opqrapp.r6.prod` | 시험 데이터 | `https://r6-beta.exe.xyz` |
| 기존 r6 Beta | `com.opqrapp.r6.beta` | 이전 베타 전용 사본 | `https://r6-beta.exe.xyz` |

## 앱별 저장 공간

닷빔 통합 앱은 **설정 → 앱 → 업데이트 및 서버** 또는 로그인 화면에서 서버를 고릅니다. 앱을 시작할 때 선택한 한 서버만 허용합니다. 변경을 확인하면 열려 있는 문서를 저장하고 다시 실행합니다. 서버 전환은 로그아웃과 다릅니다. 이전 서버의 세션과 미전송 자료를 유지하며 다른 서버에 복사하지 않습니다. 업데이트 구독은 서버와 별도로 이 Mac에 저장합니다.

각 앱은 자기 번들 ID에 연결된 macOS 설정과 키체인을 사용합니다. `~/Library/Application Support/<번들 ID>/`에 워크스페이스와 첨부 파일(`Workspaces/`), 단독 개요 사본(`Outlines/`)을 보관합니다. 다른 앱과 워크트리의 전용 폴더는 열거나 저장 위치로 사용할 수 없습니다. [문서 링크](collaboration.md#문서나-특정-행을-가리키는-링크)는 동기화 서버를 구분합니다.

워크스페이스는 앱 안에서도 서버와 계정별로 나뉩니다. 통합 앱은 외부 단독 `.r6` 파일을 원본에서 편집합니다. 개발 앱과 이전 r6 Beta에서 만든 전용 사본은 원래 앱에 남습니다. 계정별로 관리하려면 워크스페이스에 문서를 가져오세요.

예전 로컬 `--channel beta`와 `--channel prod` 빌드는 각각 설치판과 같은 ID를 썼습니다. 설치판에서 기존 편집과 미전송 자료를 계속 사용할 수 있도록 데이터 폴더와 키체인은 그대로 두세요. 구형 로컬 앱은 정상 종료한 뒤 앱 번들만 압축 보관하세요. 새 개발 앱은 이 자료를 자동으로 복사하지 않습니다.

## 로그인과 개발 설정

추가 워크트리의 로컬 편집용 앱을 제외한 모든 앱에서 Google 로그인이 필요합니다. 로그인 성공 시 닷빔의 기기 세션을 발급합니다. 처음 가입하면 개인 조직과 멤버십을 만듭니다. 로그인 후 개인 조직의 기본 워크스페이스를 바로 열고 처음 쓰는 계정에는 빈 문서를 준비합니다. 로그인만으로 기존 Mac의 자료를 서버에 올리지 않습니다. [앱 사용법](../apps/desktop/README.md)과 [서버 API](../apps/server/README.md#http-계약)를 참고하세요.

- Google 프로젝트와 **Desktop app** OAuth 클라이언트를 dev·beta·prod별로 구분합니다. 맥앱은 로그인을 위해 `openid email`을, 사용자 이름과 사진 표시를 위해 `profile`을 요청합니다. 모든 Google 계정으로 가입할 수 있게 하려면 베타와 운영의 대상 사용자를 외부로 설정하고 [공개 전 준비 사항](https://developers.google.com/identity/protocols/oauth2/production-readiness/policy-compliance)을 확인하세요. 테스트 상태에서는 Google이 허용한 계정만 로그인할 수 있습니다.
- 개발용 Desktop OAuth JSON은 Mac의 `~/.config/r6/google-oauth-dev.json`에 두고 소유자만 읽도록 설정합니다. 저장소·앱 번들·로그·백업에는 넣지 않습니다. 원본 체크아웃에서는 `./script/server.sh dev run`으로 시작하고 Control-C로 종료합니다.
- 각 VM에는 해당 채널의 Desktop OAuth JSON을 `/etc/r6-google-oauth.json`에 별도로 설치합니다. 소유자는 root, 모드는 0600입니다. [서비스](../apps/server/deploy/r6-sync.service)는 systemd의 `LoadCredential`로 이 파일을 읽습니다. Google 로그인 코드를 교환하는 동안 서버가 Google에 HTTPS로 접속할 수 있어야 합니다.

## 추가 워크트리에서 개발할 때

- Go 1.27이 필요합니다. `./script/build_and_run.sh`는 로컬 편집용 앱을 열고 `--with-sync`를 추가하면 변경과 첨부까지 전송하는 앱을 엽니다. 두 앱 모두 전용 서버를 자체 실행합니다.
- 두 모드 모두 `--verify`를 붙이면 테스트 VM에서 앱과 전용 서버의 시작을 확인한 뒤 둘 다 종료합니다. 로컬 Mac에서 실행 중인 개발 앱은 그대로 유지됩니다.
- 로컬 앱에 저장된 Google 계정이 없으면 워크트리 전용 개발 계정으로 바로 시작합니다. OAuth 설정 없이 사용할 수 있으며 앱은 개발 세션을 키체인에 저장하지 않습니다. 같은 워크트리에서 재실행하면 개발 계정의 문서가 유지됩니다. **로그아웃…**을 선택하면 Google 로그인을 시험할 수 있습니다.
- 두 앱은 각각 `~/Library/Application Support/<번들 ID>/` 아래 별도의 `Workspaces/`와 `Server/`를 사용합니다. 포트와 자료는 실행을 반복해도 유지합니다. 저장한 포트를 다른 프로세스가 사용하면 오류를 표시하므로 `Server/port`를 편집하지 마세요. 앱과 helper 사이의 실행별 확인 값은 사용자 세션과 별개입니다.
- 워크트리의 Git 관리 디렉터리에서 `r6-dev-id`를 보관합니다. 워크트리를 지웠다가 같은 경로에 다시 만들면 새 ID를 발급합니다. 외부 `.r6` 파일은 워크트리 전용 사본으로 편집합니다.
- 워크트리를 제거하기 전에 `./script/build_and_run.sh --stop`으로 두 앱과 전용 서버를 종료합니다. 작업 폴더를 지워도 출력된 데이터 폴더와 미전송 편집은 남습니다.

### 동기화용 개발 앱에서 다른 계정과 공유하기

**개인에게 바로 공유**하려면 초대받을 사람이 같은 Mac에서 **같은 워크트리의 dotbeam Dev Sync**에 본인의 Google 계정으로 한 번 로그인해야 합니다. 테스트용 계정 두 개를 번갈아 쓴다면 동기화가 끝난 뒤 계정 메뉴에서 **로그아웃…**을 선택하고, 두 번째 계정으로 로그인한 뒤 원래 계정으로 돌아오세요. **공간 공유 → 이메일**에서 두 번째 계정의 주소와 권한을 지정하고 **검토**한 뒤 **바로 공유**를 확인하세요. 다른 워크트리나 베타 서버에 로그인한 이력은 이 서버에서 사용할 수 없습니다.

**첫 로그인 전에 초대**하려면 **공간 공유 → 이메일**에서 주소와 권한을 입력하고 **검토**한 뒤 **초대 메일 보내기**를 확인하세요. 수신자는 초대받은 주소로 로그인하고 **조직 관리 → 전체 → 받은 초대**에서 수락해야 합니다. [워크스페이스 초대](collaboration.md#워크스페이스-초대)는 해당 공간에만 적용됩니다.

### 서버 관리자

서버를 시작할 때 `R6_ADMIN_EMAILS`에 관리자 이메일을 쉼표로 구분해 지정합니다. 예를 들어 `R6_ADMIN_EMAILS=admin@example.org,ops@example.org`입니다. 비어 있거나 형식이 잘못되면 관리자 페이지가 비활성화됩니다. 변경 후 서버를 재시작하세요. 서버는 허용 주소와 최초로 확인한 Google 계정을 함께 검사합니다. 이메일을 다른 사람이 넘겨받아도 권한을 승계하지 않습니다.

**dotbeam Dev Sync**에서는 해당 앱의 `~/Library/Application Support/<번들 ID>/AdminEmails`에 같은 형식으로 저장하고 앱을 다시 시작하세요. `Server` 폴더와 같은 위치에 두고 파일 권한은 `600`으로 설정하세요. 이 설정은 해당 개발 앱의 전용 서버에만 전달됩니다. 초대할 사람을 이 파일에 추가할 필요는 없습니다.

허용된 계정으로 로그인하면 **조직 관리 → 서버**에서 등록 계정과 메일 발송 설정, 로그를 확인할 수 있습니다. 워크스페이스 **공유 및 초대**는 현재 계정이 관리하는 공간에만 표시됩니다.

### 동기화용 개발 앱의 조직 초대 메일

`./script/build_and_run.sh --with-sync --build`로 만든 **dotbeam Dev Sync**에서 조직 또는 워크스페이스 초대나 재전송을 확정하면 `invite@r6.opqr.app`에서 실제 이메일을 보냅니다. 기존에 저장된 초대는 자동 발송하지 않습니다. **조직 관리 → 해당 조직 → 멤버**에서 초대받은 주소 옆 **⋯ → 초대 재전송…**을 누르고 `재전송`을 입력하세요.

- 초대를 보낸 Mac에서 메일의 **개발 앱에서 받은 초대 열기**를 누르면 해당 워크트리의 앱이 열립니다. 메일 서비스가 앱 링크를 차단하면 표시된 전용 주소를 브라우저 주소창에 붙여 넣거나, 앱을 실행한 뒤 **실행 중인 개발 앱에서 열기**를 누르세요. 두 번째 링크는 이 앱의 전용 서버가 실행 중이어야 작동합니다.
- 수신자는 초대를 받은 Google 계정으로 로그인해 참여를 확정합니다. 링크는 계정이나 초대 ID, 로그인 정보 없이 앱과 패널만 지정합니다. 다른 Mac이나 다른 워크트리에는 이 서버의 초대가 없습니다.
- 빌드에는 전용 URL 스킴과 `fnox` 실행 경로만 기록합니다. 전용 서버는 발송할 때 workkit의 `projects/r6/dev-email/fnox.toml`에서 `R6_EMAIL_ACCOUNT_ID`와 `R6_EMAIL_API_TOKEN`을 읽어 [Cloudflare Email Service](https://developers.cloudflare.com/email-service/get-started/send-emails/)를 호출합니다. `~/prjs/personal/workkit/workkit env check r6 -e dev-email`로 설정을 확인하세요. `fnox` 설치 경로가 바뀌면 앱을 다시 빌드하세요.
- 로컬 편집 앱, 검증용 빌드와 원본 체크아웃의 개발 서버는 초대 메일을 발송하지 않습니다. 문서나 워크스페이스를 직접 공유할 때도 메일이 발송되지 않습니다.

## 운영자 설정

로컬 도구에는 Python 3.11 이상, uv, Go 1.27, OpenSSL, workkit의 fnox와 age가 필요합니다. VM에는 Python 3.11 이상과 SQLite 3.37 이상, systemd, flock이 필요합니다. 기존 workkit 설정은 `~/prjs/personal/workkit`에서 `./workkit env check r6`로 확인합니다.

| 설정 | 보관 위치·권한 |
|---|---|
| `EXE_TOKEN` | 로컬 workkit `infra`의 관리 키입니다. CI에서는 환경별로 대상 태그와 명령을 제한한 별도 키를 사용합니다. |
| `EXE_VM_TOKEN` | 비공개 HTTPS 프록시 점검 전용입니다. `init`은 없을 때만 8787 포트에 한정한 키를 발급합니다. 공개 상태에서는 전송하지 않습니다. |
| `R6_PROBE_TOKEN` | beta·prod 각각 별도의 64자리 소문자 16진수 난수입니다. VM의 `/etc/r6-sync.env`에 설치합니다. `/internal/status` 전용이며 사용자 요청은 401로 거부합니다. 기존 공용 토큰과 다른 새 값을 준비합니다. |
| `R6_AGENT_ENCRYPTION_KEY` | 조직 에이전트를 사용할 때 VM의 별도 파일 `/etc/r6-agent.env`에 준비합니다. 파일은 root 소유로 권한을 0600으로 제한하고 `R6_AGENT_ENCRYPTION_KEY=<32바이트 난수의 표준 Base64 값>` 한 줄을 넣습니다. 환경별로 다른 키를 사용하고 복구를 위해 서버 밖에 따로 보관하세요. 배포할 때 갱신하는 `/etc/r6-sync.env`에는 넣지 마세요. |
| `R6_VM_VISIBILITY` | CI 환경별 변수입니다. 예상 상태를 `private` 또는 `public`으로 정확하게 지정합니다. 수동 명령은 기본적으로 비공개를 예상하며 공개 상태에서만 `--visibility public`을 붙입니다. |

### 조직 초대 메일

베타 VM의 `r6-sync.service`는 선택적으로 `/etc/r6-email.env`를 읽습니다. 파일은 root 소유, 권한 0600으로 두고 아래 두 값만 설정합니다. 계정 ID에는 workkit의 `r6/infra`에서 관리하는 32자리 16진수 값을 사용합니다.

```dotenv
R6_EMAIL_ENDPOINT=https://r6-beta-email.int.exe.xyz
R6_EMAIL_ACCOUNT_ID=<계정 ID>
```

베타 서버는 `invite@r6.opqr.app`에서 통합 r6 앱의 [조직 초대 링크](collaboration.md#조직-초대-링크) `r6://beta/invitations`를 보냅니다. 프록시가 Cloudflare 인증을 처리합니다. GitHub와 VM에는 Cloudflare API 토큰을 배포하지 않습니다. 발송이 제한된 주소나 설정이 없는 서버에서도 앱의 초대 목록과 참여·거절은 사용할 수 있습니다. 운영 VM에는 이 베타 설정을 적용하지 않습니다.

### 서버 접속 확인

운영자 설정과 Google 비밀값은 앱에서 받지 않습니다. 기존 사용자용 `R6_SYNC_TOKEN`과 앱에 제공했던 VM 키는 폐기하고, 비공개 점검이 필요하면 운영자 전용 VM 키를 사용하세요. 서버 교체 전후에 `HEAD /internal/status`가 204를 반환하고 같은 키로 `GET /v1/me`가 401을 반환해야 합니다.

## 배포와 검증

[배포 승인 절차](../AGENTS.md)에 따라 각 작업 직전에 환경, SHA와 태그, 작업과 영향을 알리고 답변을 기다립니다. 베타와 운영은 따로 승인받습니다. 자동 배포를 유발하는 푸시·머지·릴리스, 실패 후 재시도와 수동 복귀에도 적용됩니다. 아래는 운영자를 위한 절차이며 문서 자체는 승인이 아닙니다.

**워크스페이스 이메일 초대를 지원하는 서버로 처음 전환할 때는 전체 백업과 카탈로그 버전 10을 읽을 수 있는 복구용 서버를 먼저 준비하세요.** 새 서버는 기동 검증을 마치기 전에 카탈로그를 버전 10으로 갱신합니다. 기존 조직 초대와 역할은 유지됩니다. 조직 에이전트의 토큰을 복구하려면 [서버 암호화 키](../apps/server/README.md#조직-에이전트)도 별도로 보관하세요. 이후 설치가 실패하면 자동 복구가 구버전 실행 파일을 되돌려도 서버가 시작되지 않을 수 있습니다. [서버의 데이터 보존 안내](../apps/server/README.md)를 확인하고 백업·복원 도구도 함께 갱신하세요. 구버전은 공간 등록과 자료 이관 때 관리자 권한을 확인하지 않으므로 카탈로그의 버전 번호만 낮추면 일반 멤버의 요청을 허용할 수 있습니다.

### 최초 전환

1. 운영 자료의 백업을 확보한 뒤 구버전 앱에 업데이트가 필요함을 안내합니다. 해당 VM이 **비공개**인지 확인합니다. 새 VM을 준비할 때만 `./script/server.sh beta init`을 사용합니다. VM 이름, 태그, 주소, 8787 포트, 예상 공개 상태가 일치하지 않으면 배포를 중단합니다. 일반 배포와 전환 도구 모두 공개 상태를 바꾸지 않습니다.
2. 위의 채널별 자격 증명과 OAuth 파일을 준비합니다. 최초 전환에는 중단 시간이 있습니다. 승인을 받고 로컬에서 `./script/server.sh beta transition`을 실행합니다. [설치기](../apps/server/deploy/install.sh)는 백업과 같은 잠금 안에서 기존 소켓과 서비스를 멈추고, 최종 백업을 만들어 복원한 파일과 원본을 비교합니다. 기존 UUID 폴더는 `/var/lib/r6-sync/legacy/`에 격리합니다.
3. 새 서버는 `v2/catalog.sqlite`에 사용자와 조직 정보를, `v2/<UUID>/`에 워크스페이스를 보관합니다. 전환에 실패하면 기존 서버를 자동 재시작하지 않습니다. 서비스 상태와 전환 전 백업을 확인하고 원본과 새 데이터를 모두 보존하세요.
4. 비공개 상태에서 `./script/server.sh beta verify`와 `./script/server.sh beta exercise`로 검사합니다. `exercise`는 브라우저에서 시험 계정으로 로그인하고 해당 개인 조직에 약 192 MiB의 시험 자료를 만듭니다. 128 MiB 원본, 64 MiB 작업의 재전송, 20초 대기와 백업을 시험합니다. 작업이 끝나면 이 시험 세션의 폐기를 요청합니다. 시험 공간은 서버에 남습니다.
5. 인증과 조직 격리 검사를 통과한 뒤에만 별도로 승인받아 [HTTPS 프록시](https://exe.dev/docs/proxy)의 공개 상태를 바꿉니다. 대상 채널의 CI 변수도 갱신합니다. `./script/server.sh beta verify --visibility public`과 `./script/server.sh beta exercise --visibility public`을 실행합니다. 일반 Mac에서 처음 로그인하는 두 계정이 서로의 공간을 보지 못하는지 확인하세요. 인증 헤더나 요청 크기·대기 시간이 충족되지 않으면 공개를 중단합니다.
6. 베타 검증이 끝난 동일한 코드로 운영의 최초 전환을 따로 진행합니다. 환경 이름과 명령 대상은 `prod`로 바꿉니다. 시험 자료를 게시하는 `exercise`는 베타 전용입니다.

### 기존 자료 이관

기존 사용자가 새 앱에 로그인해 개인 조직을 만든 뒤, 운영자가 이관 대상 서버·원격 UUID·기존 사용자 ID·조직 ID·표시 이름을 각각 확인합니다. 베타 시험 공간, 게시하지 못한 공간과 확인되지 않은 자료는 격리 상태로 유지합니다. 기존 Mac의 로컬 ID와 서버의 원격 UUID는 다를 수 있습니다.

현재 백업을 확보합니다. [R2 백업](r2-backup.md)을 사용하면 첨부 타이머를 멈추고 실행 중인 첨부 전송과 검사가 끝났는지 확인합니다. 서비스와 소켓, Litestream을 정지합니다. VM에서 아래와 같이 실제 값을 지정해 예상 변경과 작업·행 수를 확인합니다. `CHANNEL`은 `beta` 또는 `prod`, 각 ID는 대문자 UUID입니다.

```sh
sudo flock -n /run/r6-sync.lock sudo -u r6-sync /usr/local/sbin/r6-data \
  "$CHANNEL" /var/lib/r6-sync import "$WORKSPACE_ID" "$USER_ID" "$ORG_ID" "$NAME"
```

적용할 때만 같은 명령 끝에 `--apply`를 붙입니다. [이관 도구](../apps/server/deploy/r6-data)는 서버 쓰기 잠금과 대상 조직에서 기존 사용자의 관리자 권한을 확인합니다. 원본을 보존한 채 작업 원문과 순번·해시, 첨부와 행 수를 대조합니다. 검증한 뒤 카탈로그에 공간과 기존 사용자 연결을 함께 등록합니다. 같은 매핑은 다시 실행해도 중복 등록하지 않고, 다른 매핑이나 손상이 발견되면 중단합니다. 승인한 전환 절차에 따라 소켓과 서비스를 시작한 뒤 기존 계정으로 Mac 사본을 다시 연결합니다. R2가 설정된 경우 Litestream과 타이머를 다시 시작하고 이관한 공간까지 복원 검사합니다.

### GitHub Actions 자동 배포

[릴리스 버전 규칙](../AGENTS.md#릴리스-버전)에 따라 서버의 최신 정식 버전에서 기본적으로 패치를 1 올립니다. 메이저나 마이너는 사용자가 명시적으로 요청할 때만 올립니다. 예를 들어 `server-v0.1.0` 다음은 `server-v0.1.1`입니다. `main`에서 자동 배포하는 서버 베타에는 버전 태그를 붙이지 않습니다.

| 대상 | 배포 조건 | 실행 내용 |
| --- | --- | --- |
| [베타](../.github/workflows/server-beta.yml) | `main`에 서버 또는 배포 코드가 머지되거나 직접 푸시됨 | 서버와 배포 도구를 검사하고 푸시된 커밋에서 빌드해 베타에 배포합니다. |
| [운영](../.github/workflows/server-prod.yml) | `server-v0.1.1` 같은 태그로 정식 GitHub Release 발행 | 베타에서 검증한 서버 코드와 일치하는지 확인하고 릴리스 태그의 커밋에서 새로 빌드해 운영에 배포합니다. |

베타는 `apps/server/`의 소스와 설치 파일, `script/deploy.sh`, `script/server.sh`, `script/ops/`의 Python 파일과 두 워크플로를 감시합니다. 데스크톱, 문서, 서버의 `.gitignore` 또는 `daily_backup.py`만 바뀌면 건너뜁니다. 경로를 바꿀 때는 [운영 승격 검사](../script/ops/promotion.py)의 `SERVER_PATHS`도 맞춰 주세요.

**정식 릴리스**는 베타 성공 후 GitHub의 **Releases → Draft a new release**에서 `main`을 대상으로 새 태그를 만들고 **Publish release**를 누릅니다. 태그만 푸시하거나 초안을 저장하거나 프리릴리스를 발행하면 운영에 배포되지 않습니다. [프리릴리스를 정식으로 전환](https://docs.github.com/en/webhooks/webhook-events-and-payloads?actionType=released#release)해도 같은 버전 규칙을 적용합니다.

- 태그 커밋부터 `main`의 첫 번째 부모를 따라 가장 가까운 베타 실행을 찾습니다. 베타 이후 앱만 수정했다면 최신 `main`에서 릴리스를 발행할 수 있습니다. 베타 성공 기록이 없거나 서버·배포 파일이 다르면 중단합니다.
- 각 환경에서 Go 테스트를 실행하고 새 임시 경로에 Linux amd64 실행 파일을 만듭니다. 그 파일로 소켓 인계를 검사한 뒤 같은 파일을 VM에 전송합니다. 두 워크플로 사이에 바이너리를 주고받지 않습니다.
- 같은 환경의 배포는 한 번에 하나씩 실행합니다. 전송 중 보류되거나 배포가 실패하면 [평소 배포](#평소-배포) 절차에 따라 실제 상태를 확인하세요. 운영 배포를 재시도할 때는 **Re-run all jobs**를 선택해 태그와 베타 성공 여부부터 다시 확인하세요.

### GitHub 배포 토큰

[저장소의 Settings → Environments](https://github.com/opqrapp/r6/settings/environments)에서 `beta`와 `prod`를 만듭니다. [배포 대상](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)은 `beta`에 브랜치 `main`, `prod`에 태그 `server-v*`만 허용하세요. 저장소 규칙에서 이 브랜치와 태그의 변경 권한도 제한하세요.

각 환경의 Secrets에 `EXE_TOKEN`, `R6_PROBE_TOKEN`과 [피드백용 GitHub App 정보 세 개 및 첨부 열람용 토큰](feedback.md#github-actions와-서버-설정)을 등록합니다. 비공개 환경에는 `EXE_VM_TOKEN`도 필요합니다. Variables에 `R6_VM_VISIBILITY`를 지정합니다. 운영 승격 검사는 GitHub가 제공하는 토큰을 사용합니다.

**배포 키 발급**은 exe.dev에 SSH로 접속 가능한 Mac에서 진행합니다. 아래 예시는 [명령과 대상 VM을 제한](https://exe.dev/docs/https-api-run-on-vm#quick-start)하고 만료 기간을 1년으로 설정합니다. 각 발급 결과를 해당 환경의 `EXE_TOKEN`에 등록하세요.

```sh
ssh exe.dev 'ssh-key generate-api-key --label=r6-ci-beta --tag=r6-sync-beta --cmds="ls,share show,ssh r6-beta" --exp=1y'
ssh exe.dev 'ssh-key generate-api-key --label=r6-ci-prod --tag=r6-sync-prod --cmds="ls,share show,ssh r6-prod" --exp=1y'
```

### 평소 배포

자동 배포는 최초 전환을 수행하지 않습니다. 수동 배포는 비공개 VM에서 `./script/server.sh beta deploy`, 공개 VM에서 `./script/server.sh beta deploy --visibility public`을 사용합니다. 운영은 같은 실행 파일과 설치 자료의 로컬 베타 검증 기록이 있어야 합니다. 배포 중에는 별도 백업을 시작하지 마세요.

- `HEAD /internal/status`의 `X-R6-Transfer-Active`가 1이거나 상태를 확인할 수 없으면 설치를 보류합니다. 베타에서는 `GET /internal/status?wait=20`과 연속 HEAD로 인계를 확인합니다. 소켓 실행 ID는 유지되고 서비스 실행 ID는 바뀌어야 합니다.
- 일반 교체 실패 시 설치기는 직전 인증 서버와 설정으로 자동 복귀를 시도합니다. 최초 전환 이전의 공용 토큰 서버로 복귀하지 않습니다. 데이터는 자동으로 과거 상태로 되돌리지 않습니다.
- 외부 점검 실패 시 새 서버가 이미 실행 중일 수 있습니다. 해당 채널의 `status`, `logs`, `verify`로 상태를 확인하고 재시도 전 승인을 받습니다. CI는 전후에 같은 점검 키를 사용하므로 키 교체 시 먼저 로컬에서 교체를 검증한 뒤 CI 값을 갱신합니다.

## 백업과 복원

`beta`와 `prod` VM에서 [Litestream과 첨부 증분 백업](r2-backup.md)을 한 번씩 설정하면 Mac이 꺼져 있어도 R2로 복제합니다. 새 VM에는 자격 증명을 따로 등록해야 합니다. 기존 전체 백업은 격리된 구자료까지 포함하므로 병행합니다.

`./script/server.sh prod backup`은 소켓과 서비스를 멈추고 저장 경로 전체를 백업한 뒤 실행 상태를 복구합니다. 공개 상태에서는 `--visibility public`을 추가합니다. 백업은 원격 파일의 SHA-256을 대조한 뒤 Mac의 `~/Library/Application Support/r6-backups/prod/`에 보관합니다. 모든 조직의 자료가 있으므로 폴더 접근을 제한합니다.

운영 백업을 검증한 뒤 `python3 script/ops/daily_backup.py --install`로 매일 04시 15분에 실행하도록 설치합니다. 공개 상태이면 `--public`도 붙입니다. 예약은 Mac의 로그인과 네트워크, 관리 키가 필요합니다. 도구나 공개 상태가 바뀌면 갱신합니다. 오래된 백업은 자동으로 삭제되지 않습니다.

전환 이후의 백업은 기존 데이터와 **다른 새 경로**에 복원합니다. 저장소 루트에서 다음 명령을 사용합니다.

```sh
python3 -I apps/server/deploy/r6-data "$CHANNEL" "$NEW_DIRECTORY" restore "$ARCHIVE"
```

복원 도구는 채널, 카탈로그 무결성과 외래 키, 이벤트와 원본을 검사하고 복원본의 모든 기기 세션과 대기 중인 조직·워크스페이스 초대와 관리 이관 요청을 폐기합니다. 로그인 시도는 메모리에만 있어 복원되지 않습니다. 전환 이전의 백업은 카탈로그가 없으므로 별도 경로에 보존하고 최초 전환 절차로 처리합니다.

실제 복구는 별도 승인 후 진행합니다. R2를 사용하면 첨부 타이머를 멈추고 백업·검사가 끝났는지 확인합니다. 설치·백업과 같은 잠금에서 서비스와 소켓, 사용 중인 Litestream을 멈추고 현재 자료도 따로 보관하세요. 복원한 전체 트리를 대상 경로에 배치하고 소유자를 `r6-sync`로 지정합니다. [R2 복구 절차](r2-backup.md#별도-경로에-복원)에 따라 기존 복제 메타데이터와 환경 파일을 별도 보관하고 새 접두사로 다시 설정합니다. 서버 재시작 후 재로그인하여 새 사본으로 확인하고 기존 Mac의 미전송 작업과 대조하세요.
