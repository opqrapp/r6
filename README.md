<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/logo-ko-sky.svg">
    <img width="288" src="docs/brand/logo-ko-navy.svg" alt="닷빔 (dotbeam)">
  </picture>
</h1>

**생각이 자라는 공간.**

닷빔(dotbeam)은 한글로 메모를 쓰고 하위 항목을 묶어 옮길 수 있는 macOS 아웃라이너입니다. 워크스페이스마다 폴더와 개요 문서, 일반 파일을 모아 관리합니다. 개인 작업과 공유받은 자료를 [한 창에서 함께 열 수 있습니다](apps/desktop/BloodUI/README.md#한-창에서-여러-공간-쓰기).

[브랜드 가이드와 원본](docs/brand/README.md) · [데스크톱 앱 사용법과 단축키](apps/desktop/BloodUI/README.md) · [UI 용어 사전과 살펴보기](docs/ui-glossary.md) · [문서 공유와 공동 편집](docs/collaboration.md) · [워크스페이스 저장 설계](docs/workspace-storage.md) · [코드 구성 원칙](docs/engineering.md) · [MVP 기획 문서](output/pdf/r6-mvp.pdf)

## 저장소 구조

| 경로 | 역할 |
| --- | --- |
| [apps/desktop](apps/desktop) | [Blood 화면과 편집기](apps/desktop/BloodUI), Blood 저장소와 동기화, Objective-C 네이티브 연동과 테스트 |
| [apps/mobile](apps/mobile) | 모바일 앱 예정 |
| [apps/server](apps/server/README.md) | Google 로그인과 워크스페이스 접근 권한를 관리하는 Go·SQLite 서버 |
| [packages/outline](packages/outline) | Blood로 구현한 개요 트리, 편집 규칙, `.r6` 파일 형식과 테스트 |
| [packages/desktop-ui](packages/desktop-ui) | 닷빔과 Blood 앱이 공유하는 데스크톱 UI 컴포넌트, 테마와 예제 갤러리 |
| [script](script) | 저장소 루트에서 실행하는 빌드와 검사 명령 |

제품별 코드와 테스트는 해당 `apps` 폴더에 둡니다. 여러 제품에서 쓰는 문서 규칙은 `packages/outline`에서 관리합니다. 데스크톱 빌드는 Blood 정적 라이브러리와 macOS API를 호출하는 Objective-C 코드를 Clang으로 연결합니다.

## macOS 앱 설치

[GitHub Releases](https://github.com/opqrapp/r6/releases)에서 **Desktop release**가 완료된 버전의 `.pkg`를 열어 설치합니다. 정식과 베타 모두 `/Applications/dotbeam.app`에 설치됩니다. **설정 → 앱 → 업데이트 및 서버**에서 베타 구독과 동기화 서버를 따로 선택하세요. 기존 **r6 Beta**의 전용 사본과 로그인 정보는 그대로 남습니다. [설치·업데이트 및 릴리스 발행](docs/desktop-release.md)을 참고하세요.

## macOS 앱 실행

Apple Silicon Mac에서 macOS 15 이상을 대상으로 빌드합니다. Xcode 또는 Command Line Tools, Go 1.27과 [Blood](https://blood-lang.org/)가 필요합니다. 코어와 데스크톱은 [Blood 0.0.27](https://github.com/anomalyco/blood/releases/tag/v0.0.27)을 사용합니다. 닷빔과 [Desk UI](packages/desktop-ui)는 [같은 잠금 파일](packages/desktop-ui/package.lock)로 Blood UI 0.0.27과 Metal 렌더러를 사용합니다. [네이티브 호스트](apps/desktop/BloodUI/Metal/HGCanvas.m)는 이 버전의 글자 크기 규약에 맞춰 1/64 포인트 단위로 전달합니다.

```sh
~/.blood/bin/blood toolchain install 0.0.27
./script/build_and_run.sh
```

개발 서버에는 Go 1.27이 필요합니다. 추가 워크트리의 기본 앱은 전용 서버를 실행하고 Google 로그인 없이 편집기를 엽니다. 원본 체크아웃과 `--with-sync`에서는 Google 로그인이 필요합니다. 개발용 Desktop OAuth JSON은 `~/.config/r6/google-oauth-dev.json`에 본인만 읽을 수 있도록 보관하세요. 원본 체크아웃에서는 별도 터미널에서 `./script/server.sh dev run`으로 인증·동기화 서버를 시작하세요.

Codex의 **Run**도 같은 스크립트를 실행합니다. [Blood 빌드](apps/desktop/BloodUI/core.sh)는 소스와 빌드 설정을 확인해 변경이 없으면 기존 정적 라이브러리를 재사용합니다.

로컬 실행 스크립트는 **dotbeam Dev**만 빌드합니다. 같은 체크아웃에서 같은 모드로 실행한 개발 앱에만 정상 종료를 요청합니다. 이전 이름으로 실행 중인 개발 앱도 포함합니다. 저장 확인 창이 뜨면 응답한 뒤 다시 실행하세요. 베타와 정식은 [GitHub Releases](https://github.com/opqrapp/r6/releases)에서 설치합니다.

| 앱 | 빌드 및 실행 | 앱 위치 | 기본 동기화 서버 |
| --- | --- | --- | --- |
| dotbeam Dev (원본 체크아웃) | `./script/build_and_run.sh` | `dist/dev/dotbeam Dev.app` | `http://127.0.0.1:8787` |
| dotbeam Dev · 워크트리명 | `./script/build_and_run.sh` | `dist/dev/dotbeam Dev.app` | 전용 개발 계정으로 로컬 편집 |
| dotbeam Dev Sync · 워크트리명 | `./script/build_and_run.sh --with-sync` | `dist/dev-sync/dotbeam Dev Sync.app` | 앱이 실행한 전용 서버 |

빌드만 하려면 `--build`를 추가합니다. [앱별 데이터와 서버 운영](docs/sync-environments.md)에서 Google 인증과 배포·백업 방법을 확인하세요.

### 개발 앱에서 베타 업데이트 시험하기

1. `./script/build_and_run.sh --update-preview`로 실행하면 시작할 때와 이후 5초마다 [베타 포함 피드](https://opqrapp.github.io/r6/preview/appcast.xml)를 확인합니다. 개발 앱의 빌드 번호(기본 1)보다 높은 베타가 있으면 하단 상태바에 **업데이트**가 표시됩니다. 정식 버전만 있을 때는 표시하지 않습니다.
2. **업데이트**를 눌러 팝오버에서 버전과 빌드를 확인한 뒤 **베타 ZIP 받기**를 선택하세요. 실제 배포 파일을 내려받습니다. **닫기**나 Esc로 팝오버를 닫아도 전송은 계속됩니다. 중단하려면 **다운로드 취소**를 누르세요.
3. ZIP 서명 확인이 끝나면 **재시작하여 설치**를 누르세요. 개발 앱은 설치를 건너뛰고 사용 중인 개발 앱만 다시 엽니다. 저장을 취소하면 현재 창에서 계속 편집할 수 있습니다.

개발 앱은 빌드 번호가 그대로여서 재시작 후 같은 베타 알림이 다시 표시될 수 있습니다. `--update-preview` 없이 다시 빌드하면 피드 조회가 꺼집니다. 정식·베타 배포 앱의 **재시작하여 설치**는 실제로 업데이트를 설치합니다.

### 여러 워크트리에서 개발하기

추가 워크트리에서 **Run**이나 `./script/build_and_run.sh`를 처음 실행하면 로컬 개발 계정의 **개인 작업공간**이 열립니다. Google 로그인을 시험하려면 **앱 메뉴 → 로그아웃…**을 선택하세요. 저장된 Google 계정이 있으면 다음 실행 때 그 계정을 먼저 복원합니다. 개발 계정으로 돌아가려면 로그아웃 후 앱을 다시 여세요.

동기화까지 확인하려면 같은 디렉터리에서 `./script/build_and_run.sh --with-sync`를 실행하세요. 두 앱을 동시에 열 수 있으며 워크스페이스, 최근 목록, 설정이 분리됩니다.

동기화 앱에서 처음 Google로 로그인하면 **개인** 조직의 기본 워크스페이스가 열립니다. 첫 동기화가 끝나면 **파일 → 서버판 따로 가져오기…**로 사본을 열면 두 창의 변경 사항을 비교할 수 있습니다. 워크트리를 제거하기 전에 `./script/build_and_run.sh --stop`으로 이 워크트리의 두 앱과 서버를 종료하세요. [자료 보관 위치와 격리 범위](docs/sync-environments.md#추가-워크트리에서-개발할-때)를 확인하세요.

## 여러 Mac에서 동기화

두 Mac에서 같은 동기화 서버를 선택하고 Google 계정으로 로그인합니다. 앱의 업데이트 구독은 Mac마다 다르게 설정해도 됩니다. 두 번째 Mac에서 같은 계정으로 로그인하면 개인 기본 워크스페이스를 내려받아 엽니다. 기존 파일은 [가져오기와 충돌 복구](apps/desktop/README.md#다른-mac과-동기화)를 확인하세요.

**공간** 상단에서 새 워크스페이스의 이름을 입력하세요. 공유 대상에는 **나**가 들어 있습니다. 함께 일할 사람의 이메일이나 조직을 추가하고 보기 또는 편집을 선택할 수 있습니다.

**공간**에서 공간 이름 옆 **… → 공유하기…**를 누르면 팝오버에서 공유 대상을 관리할 수 있습니다. 문서 하나만 공유하려면 **파일 → 공유하기…**를 선택하세요. 받은 자료는 **공간**에 나타납니다. [공동 편집 안내](docs/collaboration.md)에서 공유 변경과 관리 이관을 확인하세요.

동기화된 문서의 본문에서 [`@`로 사람이나 에이전트를 선택](apps/desktop/README.md#본문에서-사람에게-할당하거나-에이전트에게-요청하기)하면 `@이름`이 그 자리에 남습니다. 사람을 고르면 해당 행이 상대의 **인박스**에 할당되고, [조직 에이전트](apps/desktop/README.md#조직-에이전트와-대화하기)를 고르면 행 아래에 지시문을 댓글로 쓸 수 있습니다.

문장을 선택하고 ⇧⌘M을 누르면 바로 옆에서 [댓글과 답글](docs/collaboration.md#문장에-질문-남기기)을 주고받을 수 있습니다. 진행 중인 대화가 있으면 탭 아래 오른쪽 끝에 말풍선과 개수가 나타납니다. 말풍선을 누르면 문서의 댓글 목록이 열립니다. 사이드바의 **인박스**에는 내게 할당된 일과 나를 멘션한 댓글, 내가 참여한 대화의 답글이 모입니다.

[댓글로 아웃라인과 파일 편집](apps/desktop/README.md#댓글로-아웃라인과-파일-편집하기)을 요청할 수도 있습니다. 예를 들어 `@에디터 이 행 아래에 오늘 할 일을 추가하고 todo.md를 만들어 줘`라고 보낸 뒤 댓글에서 변경안을 검토하고 적용하세요.

추가 워크트리에서 두 계정으로 시험하려면 `Tests/WorktreeDev/collaboration.sh`를 실행하세요. 데모는 별도의 로컬 서버와 두 개의 테스트 계정을 사용합니다. `./script/build_and_run.sh --stop`은 이 데모도 함께 종료하고 데이터 경로를 출력합니다.

## 검증

아래 명령은 로컬 Mac에서 직접 빌드하고 검사합니다. **검사 창이 열리고 포커스가 잠시 바뀔 수 있습니다.** 같은 저장소의 여러 워크트리에서 요청한 UI 검사는 차례로 실행합니다. [UI 검증용 Tart VM](docs/ui-vm.md)은 별도로 선택할 때만 사용합니다.

에이전트는 사용자가 직접 `uidone`을 지시하거나 [맥앱 배포](docs/desktop-release.md#발행)를 요청했을 때만 로컬 UI 검사를 실행합니다. 일반 개발과 `devdone`에서는 UI 검사를 생략합니다. 창을 열지 않고 구조 검사, UI가 필요 없는 테스트와 검사 프로그램 컴파일까지 진행하려면 `./script/test.sh --no-ui`를 사용하세요.

```sh
./script/test.sh
./script/test.sh --sync --no-motion
apps/desktop/Tests/EditingAudit/run.sh
apps/desktop/Tests/EditingAudit/run.sh --stress
./script/test.sh --benchmark
./script/build_and_run.sh --verify
./script/build_and_run.sh --verify --with-sync
```

`--verify`는 일회용 식별자로 임시 앱을 만들어 전면 창에서 문서를 편집할 수 있는지 확인하고 앱과 전용 서버를 종료합니다. 실행 중인 개발 앱과 기존 서버는 그대로 둡니다. `--verify --with-sync`는 실제 Google 로그인 없이 메인 창에 로그인 안내가 나타나는지 확인합니다. 창을 열지 않고 첫 입력까지 걸리는 시간을 비교하는 방법은 [시작 속도 측정](docs/performance/startup.md)을 참고하세요.

같은 워크트리에서 빌드한 검사 파일을 다시 사용할 때는 아래처럼 실행하세요. 소스를 바꿨다면 위의 해당 검사 스크립트로 다시 빌드하세요.

```sh
./script/ui-native checks --panes
./script/ui-native checks --explorer-benchmark
./script/ui-native checks --history-memory
./script/ui-native audit --no-motion
```

`./script/test.sh`는 [파일 길이 검사](script/check_structure.sh) 후 Blood 단위 검사와 [데스크톱 통합 검사](apps/desktop/BloodUI/Tests/Integration), 조합·편집, 파일 저장·재열기, [워크트리별 앱 격리 검사](Tests/WorktreeDev)를 실행합니다. 워크스페이스에서는 문서 전환, 첨부와 링크, 저장 충돌과 문서 간 가지 이동도 검사합니다. [창별 조직 검사](apps/desktop/BloodUI/Tests/OrganizationDriver.m)는 임시 SQLite에 만든 두 조직의 문서로 한 창만 조직을 바꾸고 다른 창의 편집과 실행 취소 공유, 조직이 다른 창 사이의 탭 이동 거절을 확인합니다. Blood 0.0.27에서 테스트 링커는 선택된 macOS SDK를 사용합니다. 다른 호환 SDK는 `SDKROOT`로 지정할 수 있습니다.

[단축키와 명령](Tests/DesktopCommands/run.sh), [접속자와 열람 기록](Tests/DesktopPresence/run.sh), [웹 링크와 선택 도구](Tests/WebLinks/run.sh)는 각 스크립트로 따로 검사할 수 있습니다. 전체 검사에서도 같은 Blood 테스트를 실행합니다.

로컬에서 `./script/test.sh`는 유효한 Apple Development 인증서로 `.build/checks`를 자동 서명하고 검증한 뒤 실행합니다. 인증서가 여러 개면 `security find-identity -v -p codesigning`에서 사용할 인증서의 SHA-1 지문을 찾아 `R6_CHECKS_SIGN_IDENTITY`에 지정하세요. 유효한 개발 인증서가 없는 환경과 CI에서는 기존 임시 서명을 유지합니다. 지정한 지문이 일치하지 않거나 서명·검증에 실패하면 실행을 중단합니다.

`--sync`를 붙이면 Go 1.27로 서버 테스트와 빌드를 실행하고 Python 3으로 [소켓 인계와 요청 처리](apps/server/deploy/test-handoff.py)를 검사합니다. 기본 검사와 `--no-ui`에서도 임시 포트와 임시 워크스페이스로 [Blood와 Go의 왕복 동기화](apps/desktop/BloodUI/Tests/Integration/sync_roundtrip.blood)를 검사합니다. 실행 중인 서버나 개인 인증 토큰은 필요하지 않습니다.

[두 계정 통합 검사](apps/desktop/BloodUI/Tests/Integration/account_collaboration.blood)는 격리된 개발 계정의 초대와 권한 변경, 문서 공유 범위를 확인합니다. [같은 위치에 입력하기](apps/desktop/BloodUI/Tests/Integration/sync_convergence.blood)와 [참여자 위치](apps/desktop/BloodUI/Tests/presence_session_tests.blood)는 각각 동기화와 서비스 검사에서 다룹니다. 키체인 연동까지 확인하려면 `./script/test.sh --sync --sync-keychain --no-motion`을 실행하세요.

[창 검사](apps/desktop/BloodUI/Tests/Native/Checks.m)는 실제 Blood 화면에서 네 방향 분할과 탭 닫기를 확인합니다. 기본 검사에서는 두 문서를 오가며 한글과 이모지를 입력하고 저장한 본문이 유지되는지도 확인합니다. 입력과 분할 방향은 [기본 시드 `812001`](apps/desktop/BloodUI/Tests/Driver/workspace_seed.blood)로 정합니다. 같은 빌드에서 다른 시드를 쓰려면 `./script/ui-native checks --workspace-seed 812002`를 실행하세요.

[편집 회귀 검사](apps/desktop/Tests/EditingAudit/README.md)는 한글 조합과 범위 교체, 실행 취소와 다시 실행, 창 크기 변경, 이모지 경계를 검사합니다. `--stress`로 시드마다 200단계의 입력을 반복하고 `--replay`로 이전 커서 문제 세 건을 재생할 수 있습니다. `test.sh`와 `run.sh`에 `--no-motion`을 붙이면 검사 창의 이동 효과를 끌 수 있습니다.

[Blood의 화면 배치와 자동 저장](apps/desktop/BloodUI/README.md#빌드와-편집-성능-확인)과 [기능별 검사 범위](apps/desktop/BloodUI/PARITY.md)를 참고하세요. [이전 Swift 편집기 성능 측정](docs/desktop-performance.md)은 당시 빌드에서 얻은 기록입니다.

실제 입력기 검증은 별도로 필요합니다. 두벌식과 세벌식에서 ‘값’을 조합하며 지우기, ‘발송’ 직후 Return, Option-Return 한자 후보 선택·취소, 한영 전환, 조합 중 저장·창 전환은 수동 검사 항목입니다. 배포 전에는 실제 키 입력부터 화면 갱신까지의 지연과 저장 중 강제 종료 복구도 검증해야 합니다.
