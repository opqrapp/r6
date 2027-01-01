# r6 코드 구성 원칙

## 기능을 추가할 때

1. 호출하는 코드와 테스트를 먼저 읽는다. 기존 파일의 역할을 한 문장으로 설명하고, 새 동작도 그 역할에 속하는지 확인한다.
2. 관련 파일이 둘 이상이면 기능 이름으로 폴더를 만든다. 하나로 충분하면 파일 하나로 시작한다. Blood 단위 검사는 같은 기능 폴더의 `*_tests.blood`에, 제품 통합 검사는 해당 제품의 `Tests`에 배치한다.
3. 서로 다른 이유로 바뀌는 코드를 분리한다. 탐색기의 선택 범위는 [선택 처리](../apps/desktop/BloodUI/Shell/explorer_selection.blood)에서, 행 배치는 [공간 레이아웃](../apps/desktop/BloodUI/Shell/space_layout.blood)에서 다룬다.
4. 기능 안에서만 쓰는 타입과 도우미는 그 기능에 둔다. 여러 제품이 공유하는 개요 규칙은 `packages/outline`에서 관리한다.

## 데스크톱 코드에서 시작할 곳

[앱 진입점](../apps/desktop/BloodUI/Native/App.m)이 [Blood 화면](../apps/desktop/BloodUI/Scene/app.blood)을 시작한다. 편집·탐색 상태와 화면 배치는 Blood가 관리한다. [네이티브 호스트](../apps/desktop/BloodUI/Native)는 macOS 창과 입력기를 연결하고 [Blood 서비스](../apps/desktop/BloodUI/Backend)는 [저장소](../apps/desktop/BloodUI/Storage)와 [동기화](../apps/desktop/BloodUI/Sync)를 관리한다.

| 변경하려는 동작 | 구현 | 검사 |
| --- | --- | --- |
| 메뉴와 기본 단축키 | [메뉴](../apps/desktop/BloodUI/Native/Menu.m), [키 목록](../apps/desktop/BloodUI/Shell/bindings.blood) | [메뉴 상태](../apps/desktop/BloodUI/Scene/main_menu_state_tests.blood), [기본 키](../apps/desktop/BloodUI/Shell/bindings_tests.blood) |
| 사용자 단축키와 명령 팔레트 | [설정 표](../apps/desktop/BloodUI/Shell/shortcut_table.blood), [설정 저장과 해석](../apps/desktop/BloodUI/Services/shortcut_engine.blood), [팔레트](../apps/desktop/BloodUI/Shell/palette.blood) | [서비스](../apps/desktop/BloodUI/Services/shortcut_engine_tests.blood), [팔레트](../apps/desktop/BloodUI/Shell/palette_tests.blood) |
| 한글 조합과 선택 위치 복원 | [조합](../apps/desktop/BloodUI/Core/composition.blood), [선택 범위](../apps/desktop/BloodUI/Core/selection.blood) | [입력](../apps/desktop/BloodUI/Core/input_tests.blood), [편집 회귀 검사](../apps/desktop/Tests/EditingAudit/README.md) |
| 행 이동과 접기 | [가지 편집](../apps/desktop/BloodUI/Editor/branch_edit.blood), [표시할 행](../apps/desktop/BloodUI/Core/projection.blood) | [가지](../apps/desktop/BloodUI/Editor/branch_tests.blood), [행 표시](../apps/desktop/BloodUI/Core/projection_tests.blood) |
| 사이드바 분할과 아이콘 이동 | [패널 배치](../apps/desktop/BloodUI/Shell/dock.blood), [드래그](../apps/desktop/BloodUI/Shell/dock_pointer.blood) | [배치](../apps/desktop/BloodUI/Shell/dock_tests.blood) |
| 문서 탭과 분할 | [패널](../apps/desktop/BloodUI/Shell/panes.blood), [배치 저장](../apps/desktop/BloodUI/Shell/archive.blood) | [배치 복원](../apps/desktop/BloodUI/Shell/archive_tests.blood), [패널 순서](../apps/desktop/BloodUI/Tests/PaneParity) |
| 즐겨찾기 | [목록](../apps/desktop/BloodUI/Shell/pin_list.blood), [가지 저장](../apps/desktop/BloodUI/Backend/pin_service.blood) | [가지 즐겨찾기](../apps/desktop/BloodUI/Tests/Integration/workspace_pins.blood), [목록 저장](../apps/desktop/BloodUI/Services/pins_tests.blood) |
| 문서 전체 웹 게시 | [게시 패널](../apps/desktop/BloodUI/Account/publication_panel.blood), [게시 관리](../apps/server/publication.go), [읽기 전용 웹 페이지](../apps/server/public_reader.go) | [미리보기](../apps/desktop/BloodUI/Account/publication_tests.blood), [앱과 서버 간 게시 및 변경 비교](../apps/desktop/BloodUI/Tests/Integration/account_publication.blood), [게시 상태](../apps/server/publication_test.go), [웹 열람과 첨부](../apps/server/public_reader_test.go) |
| 문서에서 찾기와 바꾸기 | [일치 범위](../apps/desktop/BloodUI/Editor/document_matches.blood), [바꾸기](../apps/desktop/BloodUI/Editor/document_replace.blood), [상태와 이동](../apps/desktop/BloodUI/Scene/document_find_commands.blood), [찾기 상자](../apps/desktop/BloodUI/Shell/document_find_frame.blood) | [문서 탐색](../apps/desktop/BloodUI/Scene/document_find_tests.blood), [바꾸기](../apps/desktop/BloodUI/Editor/document_replace_tests.blood), [입력](../apps/desktop/BloodUI/Tests/FindDriver.m) |
| 전체 워크스페이스 찾기 | [검색](../apps/desktop/BloodUI/Scene/find.blood), [패턴](../apps/desktop/BloodUI/Services/find_pattern.blood), [결과 순서](../apps/desktop/BloodUI/Services/find_order.blood), [검색 문서 읽기](../apps/desktop/BloodUI/Scene/search_read.blood), [편집기 강조](../apps/desktop/BloodUI/Scene/find_view.blood), [패널](../apps/desktop/BloodUI/Shell/find_panel.blood), [서버 텍스트 조회](../apps/server/search_text.go) | [검색](../apps/desktop/BloodUI/Search/search_backend_tests.blood), [일치 범위](../apps/desktop/BloodUI/Services/find_match_tests.blood), [문서와 댓글 순서](../apps/desktop/BloodUI/Services/find_order_tests.blood), [패널](../apps/desktop/BloodUI/Tests/FindDriver.m), [서버](../apps/server/search_text_test.go) |
| 데스크톱 화면 구성 | [화면별 진입점](../apps/desktop/BloodUI/Components/screens.md), [창 구성](../apps/desktop/BloodUI/Shell/window_view.blood), [상태 전이](../apps/desktop/BloodUI/Scene/window_update.blood) | [화면 비교](performance/declarative-desktop.md) |
| 선언형 패널 | [제품 화면 연결](../apps/desktop/BloodUI/Components/README.md#패널을-선언할-때), [Desk UI 동작](../packages/desktop-ui/kit/Behaviors/Panel/README.md) | [전체 검색 전후 비교](performance/panel-library.md) |
| 전체 검색 패널 | [상태 전이](../apps/desktop/BloodUI/Scene/search_update.blood), [효과 실행](../apps/desktop/BloodUI/Scene/search_effects.blood), [헤더](../apps/desktop/BloodUI/Shell/search_view_header.blood), [목록](../apps/desktop/BloodUI/Shell/search_view_list.blood) | [동작](../apps/desktop/BloodUI/Scene/search_update_tests.blood), [화면](../apps/desktop/BloodUI/Shell/search_view_tests.blood), [전후 비교](performance/search-panel.md) |
| 탐색기와 워크스페이스 저장 | [공간 트리](../apps/desktop/BloodUI/Shell/space_tree.blood), [공간 전환](../apps/desktop/BloodUI/Scene/workspace_tabs.blood), [저장소](../apps/desktop/BloodUI/Storage) | [공간 전환](../apps/desktop/BloodUI/Scene/workspace_tabs_tests.blood), [입력과 버튼](../apps/desktop/BloodUI/Tests/ControlDriver.m), [저장소](../apps/desktop/BloodUI/Storage/save_tests.blood), [공간 격리와 전환](../apps/desktop/BloodUI/Tests/Integration/workspace_roundtrip.blood) |
| 조직 관리와 멤버 권한 | [조직 패널](../apps/desktop/BloodUI/Account/organization_panel.blood), [서버 멤버십](../apps/server/internal/catalog/membership.go) | [조직 관리](../apps/desktop/BloodUI/Tests/Integration/account_organizations.blood), [조직 권한](../apps/server/organization_access_test.go) |
| 한 창에서 여러 공간 탐색 | [탐색 필터](../apps/desktop/BloodUI/Shell/organization_switcher.blood), [조직 목록](../apps/desktop/BloodUI/Scene/organization_picker.blood), [필터 변경](../apps/desktop/BloodUI/Scene/window_organization.blood), [창 상태](../apps/desktop/BloodUI/Scene/window_scopes.blood), [조직 범위와 선택 기억](../apps/desktop/BloodUI/Backend/organization_scope.blood), [창 연결](../apps/desktop/BloodUI/Backend/window_binding.blood) | [탐색 필터](../apps/desktop/BloodUI/Shell/organization_switcher_tests.blood), [빈 목록](../apps/desktop/BloodUI/Shell/organization_empty_tests.blood), [조직 목록](../apps/desktop/BloodUI/Scene/organization_picker_tests.blood), [창 전환](../apps/desktop/BloodUI/Scene/window_organization_tests.blood), [두 창의 조직 범위](../apps/desktop/BloodUI/Tests/Integration/organization_windows.blood), [창별 편집과 실행 취소 공유](../apps/desktop/BloodUI/Tests/OrganizationDriver.m) |
| 선택 댓글과 멘션 | [인용 위치](../apps/desktop/BloodUI/Scene/comment_selection.blood), [댓글 패널](../apps/desktop/BloodUI/Sync/discussion_panel.blood), [서버 댓글 이력](../apps/server/internal/comments) | [인용](../apps/desktop/BloodUI/Sync/discussion_tests.blood), [대화와 공유](../apps/desktop/BloodUI/Tests/Integration/comment_roundtrip.blood) |
| 댓글로 아웃라인과 파일 편집 | [변경안 검토](../apps/desktop/BloodUI/Sync/discussion_agents.blood), [모델 도구](../apps/server/internal/agents/edits.go), [변경안 생성](../apps/server/agent_plan.go), [승인과 저장](../apps/server/agent_decision.go) | [댓글 전송과 변경안](../apps/desktop/BloodUI/Tests/Integration/comment_roundtrip.blood), [승인 후 동기화](../apps/server/agent_decision_test.go), [권한 변경과 충돌](../apps/server/agent_protection_test.go) |

## 명령과 인수 설계 원칙

- 명령과 방향·모드처럼 선택지가 정해진 인수는 열거형으로 정의한다. 예를 들어 패널을 오른쪽으로 나누는 동작은 `SplitPane`과 `Right`로 표현한다. 문서 ID나 행 위치처럼 실행 시 결정되는 값은 역할을 알 수 있는 이름의 인수로 전달한다.
- 숫자 코드는 Objective-C와 Blood 사이의 호출이나 기존 저장 형식을 읽고 쓰는 경계에서만 변환한다. 같은 규약의 번호와 이름은 한 곳에서 관리한다. 명령 번호와 저장소 요청 번호처럼 의미가 다른 코드는 값이 같아도 별도 타입으로 구분한다.
- 내부에서는 열거형의 항목을 명시해 분기한다. 번호 범위나 선언 순서로 명령을 분류하거나, 번호를 더하고 빼서 다른 명령을 만들지 않는다. 숫자에 상수 이름만 붙이고 같은 방식으로 계산하는 것도 피한다.
- 경계 테스트에서 기존 번호와 인수의 왕복 변환을 확인한다. 알 수 없는 번호나 허용되지 않은 인수 조합으로 명령이 실행되지 않는지 검사한다. 내부 동작 테스트도 호출부와 같은 열거형을 쓴다.

## 메뉴 명령을 추가할 때

1. [AppKit 메뉴](../apps/desktop/BloodUI/Native/Menu.m), [명령 팔레트](../apps/desktop/BloodUI/Shell/palette.blood), 단축키와 클릭이 같은 동작에 대해 같은 명령과 인수를 전달하도록 한다. [Blood 명령 분기](../apps/desktop/BloodUI/Scene/dispatch.blood)와 [데스크톱 명령](../apps/desktop/BloodUI/Scene/desktop_commands.blood)에서 처리 순서를 확인한다.
2. [메뉴 상태](../apps/desktop/BloodUI/Scene/queries.blood)와 [네이티브 검증](../apps/desktop/BloodUI/Native/Commands.m)을 맞춘다. 팔레트가 열리기 전의 선택과 실행 시점의 활성 패널을 구분한다. 쓰기 명령은 실제 실행 직전에도 대상과 편집 권한을 확인한다.
3. [기본 키](../apps/desktop/BloodUI/Shell/bindings.blood)와 [명령 ID](../apps/desktop/BloodUI/Services/shortcut_commands.blood)를 확인한다. 제목이 바뀌어도 기존 ID를 유지한다. [단축키 서비스](../apps/desktop/BloodUI/Services/shortcut_engine.blood)는 [macOS 설정](../apps/desktop/BloodUI/Native/ShortcutStorage.m)을 통해 사용자 규칙을 `r6.blood.commandBindings.v1`에 저장한다. 이전 설정 복원도 함께 검사한다.
4. [키 해석기](../apps/desktop/BloodUI/Services/shortcut_bindings.blood)는 충돌하지 않는 단일 키를 메뉴에 연결한다. 조건식과 두 키 조합은 [현재 편집 상태](../apps/desktop/BloodUI/Scene/shortcut_input.blood)를 반영한다. 조건을 추가하면 [조건식 문법](../apps/desktop/BloodUI/Services/shortcut_conditions.blood)과 [허용 키 및 맥락 값](../apps/desktop/BloodUI/Services/shortcut_context.blood)을 함께 확인한다.
5. 변경한 명령의 단위 검사와 [단축키 서비스 검사](../apps/desktop/BloodUI/Services/shortcut_engine_tests.blood)를 보강한다. 실제 메뉴와 한글 조합 중 키 처리는 아래 UI 검증 순서를 따른다.

## 파일을 나눌 때

- 한 번에 한 가지 책임을 옮긴다. `Part1`, `Part2`처럼 순서로 이름을 붙이거나 여러 기능을 `Utils`에 모으지 않는다.
- 상태를 바꿀 수 있는 범위를 좁게 유지한다. 예를 들어 편집기의 행과 화면 위치를 함께 갱신할 때는 기존 갱신 경로를 거친다. 줄 수를 줄이려고 검증, 오류 처리, 주석을 없애거나 여러 문장을 한 줄에 합치지 않는다.
- [Blood 빌드](../apps/desktop/BloodUI/core.sh), [서비스 목록](../apps/desktop/BloodUI/sources.sh)과 [검사 빌드](../apps/desktop/BloodUI/build.sh)에서 대상별 포함 여부를 확인한다. 빌드 시 같은 디렉터리로 복사하는 Blood 파일은 폴더가 달라도 이름이 겹치지 않게 한다.
- 경로를 바꾸면 문서 링크와 재현 스크립트도 확인한다. 동작을 바꾸는 작업은 파일 이동과 구분해 검토한다.

## 검사 기준

저장소 루트에서 `./script/check_structure.sh`를 실행한다. `./script/test.sh`도 빌드 전에 같은 검사를 실행한다.

| 파일 길이 | 처리 |
| --- | --- |
| 299줄 이하 | 통과 |
| 300~400줄 | 경고한다. 책임을 나눌 수 있는지 검토한다. |
| 401줄 이상 | 새 파일이거나 기준보다 길어지면 실패한다. 기존 길이를 유지하거나 줄이면 경고만 한다. |

`apps/`와 `packages/`의 Swift·Blood 소스와 테스트를 검사한다. 주석, 빈 줄, 마지막 개행이 없는 줄도 센다. Git에 추가하기 전인 파일도 포함한다. 빌드 산출물, 생성 코드(`Generated/`, `*.generated.swift`, `*.generated.blood`), 외부 코드(`Vendor/`, `ThirdParty/`)는 제외한다.

기준은 작업 브랜치와 로컬 `main`의 공통 조상에 있는 같은 경로의 파일이다. 초과 파일을 줄여 병합하면 다음 작업부터 그만큼 상한이 낮아진다. 다른 경로로 옮길 때는 먼저 400줄 이하로 줄인다.

## 검증 순서

- 검사 규칙을 바꾸면 `Tests/Structure/run.sh`로 줄 수 경계값, 기존 초과 파일의 처리, 빌드 대상별 소스 목록을 확인한다.
- 일반 개발 중에는 UI가 필요 없는 회귀 검사를 실행한다. `./script/test.sh --no-ui`는 구조 검사와 UI가 필요 없는 테스트를 실행하고 검사 프로그램을 컴파일한다. `devdone`에서는 커밋 전에 구조 검사만 다시 실행한다.
- 주 에이전트와 하위 에이전트는 사용자가 직접 `uidone`을 지시하거나 [맥앱 배포](../AGENTS.md#맥앱-배포-전-로컬-검증)를 요청한 경우에만 [UI 검증 규칙](../AGENTS.md#ui-검증과-사용자-화면-보호)에 따라 로컬 Mac에서 `./script/test.sh`를 실행한다. 편집기와 화면 표시를 바꾸면 `apps/desktop/Tests/EditingAudit/run.sh`도 실행한다. 검사 창이 열리고 포커스가 잠시 바뀔 수 있다.
- `./script/build_and_run.sh --verify`로 임시 앱과 전용 서버의 시작·종료를 확인한다. 동기화 앱은 `--verify --with-sync`로 확인한다. 같은 빌드를 다시 검사하는 방법과 실제 한글 입력기 확인 항목은 [저장소 안내](../README.md#검증)에 있다.
- [UI 검증용 VM](ui-vm.md)은 사용자가 별도로 요청할 때만 `./script/ui-vm`으로 실행한다. 사용자가 직접 볼 개발 앱을 열어 달라고 요청하면 `./script/build_and_run.sh`를 사용한다.
