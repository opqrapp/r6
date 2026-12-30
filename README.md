<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/logo-ko-sky.svg">
    <img width="288" src="docs/brand/logo-ko-navy.svg" alt="파도파도 (PadoPado)">
  </picture>
</h1>

**아무리 깊이 파도, 접으면 한 줄.**

파도파도(PadoPado)는 한글로 메모를 쓰고 하위 항목을 묶어 옮길 수 있는 macOS 아웃라이너입니다. 워크스페이스마다 폴더와 개요 문서, 일반 파일을 모아 관리합니다. 오른쪽 [탐색기](apps/desktop/README.md#워크스페이스-전환과-관리)에서 여러 조직과 워크스페이스를 함께 펼치고 다른 조직의 문서도 같은 창에서 열 수 있습니다.

[브랜드 가이드와 원본](docs/brand/README.md) · [데스크톱 앱 사용법과 단축키](apps/desktop/README.md) · [문서 공유와 공동 편집](docs/collaboration.md) · [워크스페이스 저장 설계](docs/workspace-storage.md) · [코드 구성 원칙](docs/engineering.md) · [MVP 기획 문서](output/pdf/r6-mvp.pdf)

## 저장소 구조

| 경로 | 역할 |
| --- | --- |
| [apps/desktop](apps/desktop) | macOS 앱의 시작점, AppKit 편집기, 문서 관리와 테스트 |
| [apps/mobile](apps/mobile) | 모바일 앱 예정 |
| [apps/server](apps/server/README.md) | Google 로그인과 조직별 워크스페이스를 관리하는 Go·SQLite 서버 |
| [packages/outline](packages/outline) | Blood로 구현한 개요 트리, 편집 규칙, `.r6` 파일 형식과 테스트 |
| [packages/outline-swift](packages/outline-swift) | 편집 이력을 공유하는 행 트리, Blood 코어 연결과 연동 테스트 |
| [script](script) | 저장소 루트에서 실행하는 빌드와 검사 명령 |

제품별 코드와 테스트는 해당 `apps` 폴더에 둡니다. 여러 제품에서 쓰는 문서 규칙은 `packages/outline`에서 관리합니다. 현재 데스크톱 빌드는 Swift 연결 코드를 앱과 함께 컴파일하고 Blood 정적 라이브러리를 연결합니다.

## macOS 앱 설치

[GitHub Releases](https://github.com/opqrapp/r6/releases)에서 **Desktop release**가 완료된 버전의 `.pkg`를 열어 설치합니다. 정식과 베타 모두 `/Applications/PadoPado.app`에 설치됩니다. **설정 → 앱 → 업데이트 및 서버**에서 베타 구독과 동기화 서버를 따로 선택하세요. 기존 **r6 Beta**의 전용 사본과 로그인 정보는 그대로 남습니다. [설치·업데이트 및 릴리스 발행](docs/desktop-release.md)을 참고하세요.

## macOS 앱 실행

Apple Silicon Mac에서 macOS 15 이상을 대상으로 빌드합니다. Swift 6.2 이상을 지원하는 Xcode 또는 Command Line Tools와 [Blood](https://blood-lang.org/)가 필요합니다. 코어와 데스크톱은 [Blood 0.0.27](https://github.com/anomalyco/blood/releases/tag/v0.0.27)을 사용합니다. [Metal 렌더러](apps/desktop/BloodUI/package.blood)는 앱이 글자 크기를 1/16 포인트 단위로 전달하는 규약에 맞춰 v0.0.22에 별도로 고정합니다. 빌드할 때 [패키지 잠금 파일](apps/desktop/BloodUI/package.lock)과 일치하는 소스를 Blood의 공유 캐시에서 확인합니다.

```sh
~/.blood/bin/blood toolchain install 0.0.27
./script/build_and_run.sh
```

개발 서버에는 Go 1.27이 필요합니다. 추가 워크트리의 기본 앱은 전용 서버를 실행하고 Google 로그인 없이 편집기를 엽니다. 원본 체크아웃과 `--with-sync`에서는 Google 로그인이 필요합니다. 개발용 Desktop OAuth JSON은 `~/.config/r6/google-oauth-dev.json`에 본인만 읽을 수 있도록 보관하세요. 원본 체크아웃에서는 별도 터미널에서 `./script/server.sh dev run`으로 인증·동기화 서버를 시작하세요.

Codex의 **Run**도 같은 스크립트를 실행합니다. Swift는 기본으로 최적화를 끄고 최대 8개 작업을 병렬로 실행합니다. 다음 빌드부터는 `.build/desktop-blood/dev/swift/`의 결과물을 재사용해 변경의 영향을 받는 파일만 다시 컴파일합니다. Blood 코어는 기존처럼 최적화해서 빌드합니다.

로컬 실행 스크립트는 **PadoPado Dev**만 빌드합니다. 같은 체크아웃에서 같은 모드로 실행한 개발 앱에만 정상 종료를 요청합니다. 이전 이름으로 실행 중인 개발 앱도 포함합니다. 저장 확인 창이 뜨면 응답한 뒤 다시 실행하세요. 개발 앱에는 자동 업데이트가 없습니다. 베타와 정식은 [GitHub Releases](https://github.com/opqrapp/r6/releases)에서 설치합니다.

| 앱 | 빌드 및 실행 | 앱 위치 | 기본 동기화 서버 |
| --- | --- | --- | --- |
| PadoPado Dev (원본 체크아웃) | `./script/build_and_run.sh` | `dist/dev/PadoPado Dev.app` | `http://127.0.0.1:8787` |
| PadoPado Dev · 워크트리명 | `./script/build_and_run.sh` | `dist/dev/PadoPado Dev.app` | 전용 개발 계정으로 로컬 편집 |
| PadoPado Dev Sync · 워크트리명 | `./script/build_and_run.sh --with-sync` | `dist/dev-sync/PadoPado Dev Sync.app` | 앱이 실행한 전용 서버 |

빌드만 하려면 `--build`를 추가합니다. [앱별 데이터와 서버 운영](docs/sync-environments.md)에서 Google 인증과 배포·백업 방법을 확인하세요.

### 여러 워크트리에서 개발하기

추가 워크트리에서 **Run**이나 `./script/build_and_run.sh`를 실행하면 로컬 개발 계정의 워크스페이스가 열립니다. Google 로그인을 시험하려면 **앱 메뉴 → 로그아웃…**을 선택하세요. 저장된 Google 계정이 있으면 다음 실행 때 그 계정을 먼저 복원합니다. 개발 계정으로 돌아가려면 로그아웃 후 앱을 다시 여세요.

동기화까지 확인하려면 같은 디렉터리에서 `./script/build_and_run.sh --with-sync`를 실행하세요. 두 앱을 동시에 열 수 있으며 워크스페이스, 최근 목록, 설정이 분리됩니다.

동기화 앱에서 Google로 로그인하면 개인 기본 워크스페이스가 바로 열립니다. 첫 동기화가 끝나면 **파일 → 동기화 설정…**에서 **서버판 따로 가져오기…**로 사본을 열면 두 창의 변경 사항을 비교할 수 있습니다. 워크트리를 제거하기 전에 `./script/build_and_run.sh --stop`으로 이 워크트리의 두 앱과 서버를 종료하세요. [자료 보관 위치와 격리 범위](docs/sync-environments.md#추가-워크트리에서-개발할-때)를 확인하세요.

## 여러 Mac에서 동기화

두 Mac에서 같은 동기화 서버를 선택하고 Google 계정으로 로그인합니다. 앱의 업데이트 구독은 Mac마다 다르게 설정해도 됩니다. 처음 가입하면 개인 조직과 관리자 멤버십이 생성됩니다. 개인 조직의 기본 워크스페이스가 자동으로 열립니다. 두 번째 Mac에서도 같은 계정으로 로그인하면 해당 공간을 자동으로 내려받습니다. 기존 파일은 [가져오기와 충돌 복구](apps/desktop/README.md#다른-mac과-동기화)를 확인하세요.

다른 사람과 여러 공간을 함께 쓰려면 오른쪽의 **건물 아이콘 → [조직 관리](apps/desktop/README.md#조직과-멤버-관리)**에서 새 조직을 만드세요. 관리자가 멤버를 추가하면 그 조직에서 게시한 모든 워크스페이스를 함께 편집할 수 있습니다.

다른 계정과 함께 쓰려면 문서 오른쪽 위의 **공유하기**에서 상대방의 이메일과 권한을 지정하세요. **이 문서만**이 기본입니다. 상대방은 **탐색기 → 공유받은 항목**(두 사람 아이콘)에서 문서를 엽니다. [공동 편집 안내](docs/collaboration.md)에서 권한 범위와 상대방 따라가기를 확인하세요.

동기화된 문서의 본문에서 [`@`로 사람이나 에이전트를 선택](apps/desktop/README.md#본문에서-사람에게-할당하거나-에이전트에게-요청하기)하면 `@이름`이 그 자리에 남습니다. 사람을 고르면 해당 행이 상대의 **인박스**에 할당되고, [조직 에이전트](apps/desktop/README.md#조직-에이전트와-대화하기)를 고르면 행 아래에 지시문을 댓글로 쓸 수 있습니다.

문장을 선택하고 ⇧⌘M을 누르면 바로 옆에서 [댓글과 답글](apps/desktop/README.md#함께-댓글-주고받기)을 주고받을 수 있습니다. 진행 중인 대화가 있으면 탭 아래 오른쪽 끝에 말풍선과 개수가 나타납니다. 말풍선을 누르면 문서의 댓글 목록이 열립니다. 사이드바의 **인박스**에는 내게 할당된 일과 나를 멘션한 댓글, 내가 참여한 대화의 답글이 모입니다.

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

`--verify`는 일회용 식별자로 임시 앱을 만들어 전면 창과 전용 서버를 확인하고 둘 다 종료합니다. 실행 중인 개발 앱과 기존 서버는 그대로 둡니다. `--verify --with-sync`는 실제 Google 로그인 없이 동기화 앱의 로그인 창을 확인합니다.

같은 워크트리에서 빌드한 검사 파일을 다시 사용할 때는 아래처럼 실행하세요. 소스를 바꿨다면 위의 해당 검사 스크립트로 다시 빌드하세요.

```sh
./script/ui-native checks --panes
./script/ui-native checks --history-memory
./script/ui-native audit --no-motion
```

`./script/test.sh`는 [파일 길이 검사](script/check_structure.sh) 후 Blood 테스트와 Swift 연동, 조합·편집, 파일 저장·재열기, [워크트리별 앱 격리 검사](Tests/WorktreeDev)를 실행합니다. 워크스페이스에서는 문서 전환, 첨부와 링크, 저장 충돌과 문서 간 가지 이동도 검사합니다. Blood 0.0.27에서 테스트 링커는 선택된 macOS SDK를 사용합니다. 다른 호환 SDK는 `SDKROOT`로 지정할 수 있습니다.

로컬에서 `./script/test.sh`는 유효한 Apple Development 인증서로 `.build/checks`를 자동 서명하고 검증한 뒤 실행합니다. 인증서가 여러 개면 `security find-identity -v -p codesigning`에서 사용할 인증서의 SHA-1 지문을 찾아 `R6_CHECKS_SIGN_IDENTITY`에 지정하세요. 유효한 개발 인증서가 없는 환경과 CI에서는 기존 임시 서명을 유지합니다. 지정한 지문이 일치하지 않거나 서명·검증에 실패하면 실행을 중단합니다.

`--sync`를 붙이면 Go 1.27로 서버 테스트와 빌드를 실행하고 Python 3으로 [소켓 인계와 요청 처리](apps/server/deploy/test-handoff.py)를 검사합니다. 임시 포트와 임시 워크스페이스로 [Swift와 Go의 왕복 동기화](apps/desktop/Tests/Workspace/Sync/SyncRoundTrip.swift)를 검사합니다. 실행 중인 서버나 개인 인증 토큰은 필요하지 않습니다.

동기화 검사는 [두 계정의 편집기 창](apps/desktop/Tests/Workspace/Sync/CollaborationChecks.swift)에서 초대와 회수, 문서·행 링크, 참여 표시, 한글 조합, 실행 취소를 확인합니다. [같은 블록의 커서 검사](apps/desktop/Tests/Workspace/Sync/SameBlockPresenceChecks.swift)에서는 동시 입력과 조합, 저장 전후 상대 위치를 확인합니다. [네 계정 동시 편집 검사](apps/desktop/Tests/Workspace/Sync/ConcurrentCollaborators.swift)에서는 세 편집자의 같은 위치 입력과 열람자 수신, 오프라인 초안의 권한 회수·복구도 확인합니다.

키체인 연동을 검사하려면 `./script/test.sh --sync --sync-keychain --no-motion`을 실행합니다. 임시 계정의 세션과 조직 정보를 키체인에 저장하고 다시 읽은 뒤 해당 시험 항목을 삭제합니다. 탐색기와 검색에서 다른 조직의 문서를 열 때 탭과 분할 배치가 유지되는지, 각 공간에 편집 내용이 저장되는지, 실행 취소와 이름 변경, 휴지통 이동·복원이 올바르게 동작하는지도 확인합니다.

탭과 패널 배치, 창 사이 이동과 저장, 검색·즐겨찾기, 사이드바, 댓글·인박스와 조직 초안은 기본 시드 `812001`로 검사합니다. `./script/test.sh --sync --workspace-seed 812002`처럼 시드를 바꿔 조작 순서와 입력을 달리할 수 있습니다. 같은 빌드로 다시 검사할 때는 `./script/ui-native checks --sync --workspace-seed 812002`를 실행하세요.

[편집 회귀 검사](apps/desktop/Tests/EditingAudit/README.md)는 한글 조합과 저장, 실행 취소, 빈 행 들여쓰기, 작은 창에서의 커서 위치와 자동 줄바꿈 후 행 왼쪽 점의 정렬을 확인합니다. `--stress`는 같은 순서로 5,000번 편집해 화면과 저장값, 커서와 입력 기준점, 마지막으로 그린 점과 현재 행의 위치를 비교합니다. 두 검사 스크립트에 `--no-motion`을 붙이면 시스템 설정을 바꾸지 않고 이동 효과를 끌 수 있습니다.

이전 검사 기록의 `Tests/EditingAudit/run.sh`도 같은 데스크톱 검사를 실행합니다.

기본 UI 검사의 [마우스 휠 회귀 검사](apps/desktop/Tests/Editor/PointerScrollChecks.swift)는 체크박스 21개와 이미지 한 개가 있는 45행 문서에서 일반 휠 입력을 편집기에 직접 전달합니다. 세 칸 연속 입력과 한 칸씩 이동을 양방향으로 검사합니다. 화면 상단이 이미지를 통과하지 못하거나 역행·도약, 행별 커서 영역 재등록이 발생하면 실패합니다. 한 칸 입력부터 첫 1pt 이상 이동과 커서 갱신까지 걸린 시간의 95백분위가 100ms를 넘어도 실패합니다. 모니터에 표시되기까지의 시간은 포함하지 않습니다.

성능 검사는 한 행 40자, 1만 행에서 글자 삽입과 조합 갱신 각 1,000회, 자식 100개를 둔 가지 이동 100회, Return과 Backspace로 행 추가와 삭제 각 100회의 95백분위 시간을 출력합니다. 메인 스레드의 동기 처리 시간을 재며, 행 편집 검사에는 투명한 시험 창에서 애니메이션을 준비하는 시간이 포함됩니다. 실제 화면의 갱신 지연은 별도 측정 대상입니다.

[편집 이력 검사](apps/desktop/Tests/Workspace/WorkspaceHistoryBenchmark.swift)는 1만·10만 행에서 코어의 행 분할과 병합, 1만 행에서 큰 가지 교환을 각각 60회 측정합니다. 일반 문서와 번호 목록이 섞인 문서에서 편집기 분할, 실행 취소, 다시 실행도 각각 60회 측정하고 복원한 행들을 대조합니다. 빌드 후 별도로 실행하는 `--history-memory`는 1만 행 원본과 100번 분할한 이력을 함께 보관합니다. `/usr/bin/time -l`의 `maximum resident set size`는 이 시험 프로세스의 최대 상주 메모리입니다.

같은 검사에서 임시 워크스페이스의 1만 행 문서를 처음 여는 시간도 한 번 측정합니다. 한 글자 변경 후 명시 저장, 실행 취소·다시 실행, 서식 변경, 코드 블록 줄바꿈, 편집기 로드와 SQLite 읽기는 각각 20회 측정해 95백분위 시간을 출력합니다. 문서 전환은 폴더 2천 개를 추가한 뒤 이미 열린 두 문서를 20회 번갈아 선택해 측정합니다.

서로 다른 1만 행으로 구성한 문서에서는 첫 행과 끝 행 뒤에 빈 행을 추가·삭제한 뒤 저장하는 시간, 서식 변경 후 저장 시간, SQLite 읽기 시간을 비교합니다. 같은 편집을 동기화가 설정된 임시 사본에서도 반복해 전송 대기열을 기록하는 비용까지 측정합니다. 이때 네트워크 요청은 보내지 않습니다. 별도의 자동 저장 검사에서는 한 글자, 한 구간, 두 구간 편집을 비교합니다. 연속 편집 시간, 자동 저장 준비 시간, 메인 스레드의 캡처·제출·결과 반영 시간과 SQLite 커밋을 포함한 저장 전체 시간을 각각 출력합니다. 타이머 대기 시간은 제외합니다. 첨부가 하나 있는 문서를 저장용 행으로 변환하는 시간도 측정합니다. [데스크톱 성능 측정 결과](docs/desktop-performance.md)에서 변경 전후를 비교할 수 있습니다.

실제 입력기 검증은 별도로 필요합니다. 두벌식과 세벌식에서 ‘값’을 조합하며 지우기, ‘발송’ 직후 Return, Option-Return 한자 후보 선택·취소, 한영 전환, 조합 중 저장·창 전환은 수동 검사 항목입니다. 배포 전에는 실제 키 입력부터 화면 갱신까지의 지연과 저장 중 강제 종료 복구도 검증해야 합니다.
