# r6 코드 구성 원칙

## 기능을 추가할 때

1. 호출하는 코드와 테스트를 먼저 읽는다. 기존 파일의 역할을 한 문장으로 설명하고, 새 동작도 그 역할에 속하는지 확인한다.
2. 관련 파일이 둘 이상이면 기능 이름으로 폴더를 만든다. 하나로 충분하면 파일 하나로 시작한다. 테스트는 해당 제품의 `Tests`에서 같은 기능을 찾을 수 있게 배치한다.
3. 서로 다른 이유로 바뀌는 코드를 분리한다. 예를 들어 사이드바의 트리 선택은 `Workspace/Sidebar/WorkspaceSidebar.swift`에서, 셀의 모양은 같은 폴더의 `SidebarCell.swift`에서 다룬다.
4. 기능 안에서만 쓰는 타입과 도우미는 그 기능에 둔다. 여러 제품이 공유하는 개요 규칙은 `packages/outline`에서, Swift 연결은 `packages/outline-swift`에서 관리한다.

## 데스크톱 코드에서 시작할 곳

| 변경하려는 동작 | 구현 | 검사 |
| --- | --- | --- |
| 메뉴 명령과 기본 단축키 | [명령 정의와 메뉴 조립](../apps/desktop/Sources/Commands), [패널 메뉴](../apps/desktop/Sources/Workspace/Panes/UI/PaneCommands.swift) | [명령 검사](../apps/desktop/Tests/Commands) |
| 사용자 단축키와 명령 팔레트 | [설정](../apps/desktop/Sources/Workspace/Settings/Shortcuts), [설정 저장과 메뉴 실행](../apps/desktop/Sources/Commands/DesktopCommandCenter.swift), [팔레트](../apps/desktop/Sources/Workspace/CommandPalette) | [단축키 설정](../apps/desktop/Tests/Workspace/Settings/ShortcutSettingsChecks.swift), [팔레트](../apps/desktop/Tests/Workspace/CommandPalette/CommandPaletteChecks.swift) |
| 한글 조합과 선택 위치 복원 | [입력 조합](../apps/desktop/Sources/Editor/Composition.swift), [선택 범위](../apps/desktop/Sources/Editor/Selection.swift) | [입력 검사](../apps/desktop/Tests/EditingAudit/InputChecks.swift) |
| 행 이동과 접기 | [행 편집](../apps/desktop/Sources/Editor/RowEditing.swift), [표시할 가지](../apps/desktop/Sources/Editor/BranchVisibility.swift) | [편집기 검사](../apps/desktop/Tests/Editor) |
| 사이드바 분할과 아이콘 이동 | [상태바 아이콘](../apps/desktop/Sources/Workspace/Navigation/NavigationRail.swift), [사이드바 배치와 드래그](../apps/desktop/Sources/Workspace/Navigation/Dock) | [배치 복원·드래그·본문 분리 검사](../apps/desktop/Tests/Workspace/Navigation) |
| 즐겨찾기 | [사이드바 탐색](../apps/desktop/Sources/Workspace/Navigation) | [목록 검사](../apps/desktop/Tests/Workspace/WorkspaceNavigationChecks.swift), [창 검사](../apps/desktop/Tests/Workspace/WorkspaceNavigationWindowChecks.swift) |
| 문서 전체 웹 게시 | [상단 바와 미리보기](../apps/desktop/Sources/Workspace/Publishing), [게시 관리](../apps/server/publication.go), [읽기 전용 웹 페이지](../apps/server/public_reader.go) | [앱과 서버 간 게시 및 변경 비교](../apps/desktop/Tests/Workspace/Publishing), [게시 상태](../apps/server/publication_test.go), [웹 열람과 첨부](../apps/server/public_reader_test.go) |
| 전체 워크스페이스 찾기 | [검색·미리 보기와 이동](../apps/desktop/Sources/Workspace/Find), [찾기 패널](../apps/desktop/Sources/Workspace/Navigation/FindPanel.swift), [서버 텍스트 조회](../apps/server/search_text.go) | [찾기 검사](../apps/desktop/Tests/Workspace/Find), [패널 검사](../apps/desktop/Tests/Workspace/WorkspaceFindPanelChecks.swift), [서버 검사](../apps/server/search_text_test.go) |
| 탐색기와 워크스페이스 저장 | [사이드바](../apps/desktop/Sources/Workspace/Sidebar), [저장소](../apps/desktop/Sources/Workspace/Store) | [워크스페이스 검사](../apps/desktop/Tests/Workspace) |
| 조직 관리와 멤버 권한 | [조직 패널과 계정 API](../apps/desktop/Sources/Workspace/Organizations), [서버 멤버십](../apps/server/internal/catalog/membership.go) | [패널 검사](../apps/desktop/Tests/Workspace/Organizations), [조직 권한 검사](../apps/server/organization_access_test.go) |
| 선택 댓글과 멘션 | [인용 위치와 강조](../apps/desktop/Sources/Editor/Comments), [댓글 패널과 동기화](../apps/desktop/Sources/Workspace/Comments), [서버 댓글 이력](../apps/server/internal/comments) | [인용 검사](../apps/desktop/Tests/Editor/CommentAnchorChecks.swift), [대화와 공유 검사](../apps/desktop/Tests/Workspace/Comments) |
| 댓글로 아웃라인과 파일 편집 | [변경안 검토](../apps/desktop/Sources/Workspace/Comments/UI/CommentAgentActivity.swift), [모델 도구](../apps/server/internal/agents/edits.go), [변경안 생성](../apps/server/agent_plan.go), [승인과 저장](../apps/server/agent_decision.go) | [댓글 전송과 변경안](../apps/desktop/Tests/Workspace/Comments/CommentAgentProposalChecks.swift), [승인 후 동기화](../apps/server/agent_decision_test.go), [권한 변경과 충돌](../apps/server/agent_protection_test.go) |

## 메뉴 명령을 추가할 때

1. [댓글 추가](../apps/desktop/Sources/Workspace/Comments/UI/CommentCommands.swift)처럼 기능 폴더에 `DesktopCommand`로 ID, 제목과 기본 키를 선언한다. ID는 제목이 달라져도 유지한다. 보조 메뉴와 도움말은 `command.current`로 사용자가 지정한 값을 읽고, 계속 노출되는 버튼은 `DesktopCommandCenter.didChange` 알림에서 도움말을 갱신한다.
2. 내장 편집 명령은 [행 편집](../apps/desktop/Sources/Editor/RowMenuCommands.swift)처럼 명령과 selector를 묶어 [EditorCommandModule.builtIns](../apps/desktop/Sources/Editor/EditorCommandModule.swift)에 원하는 순서로 등록한다. 각 묶음은 선택 또는 개요 메뉴의 한 구역이다. ID나 키가 중복되면 해당 묶음의 등록을 건너뛰고 기록한다. 새 쓰기 동작은 [메뉴 검증](../apps/desktop/Sources/Editor/Clipboard.swift)과 실행 함수에서 모두 편집 권한을 확인한다.
3. 워크스페이스 창 대상은 [찾기](../apps/desktop/Sources/Workspace/Navigation/WorkspaceWindowNavigation.swift)처럼 `WorkspaceMenuCommand`에 selector와 검증을 연결하고 [해당 메뉴 배열](../apps/desktop/Sources/Commands/WorkspaceMenuCommand.swift)에 배치한다. [패널 분할](../apps/desktop/Sources/Workspace/Panes/UI/PaneCommands.swift)은 주 메뉴에서 실행할 때 활성 패널을 찾고 [보조 메뉴](../apps/desktop/Sources/Workspace/Panes/UI/PaneContextMenus.swift)와 버튼에서는 지정한 패널을 사용한다.
4. 앱이 주 메뉴를 조립한 뒤 `DesktopCommandCenter`에 한 번 등록한다. 명시적 ID를 부여한 `CommandMenuItem`은 단축키를 바꿀 수 있다. 팔레트는 창의 현재 응답자가 실행할 수 있는 항목을 보여 준다. 실행 직전에는 기존 선택과 대상을 복원하고 메뉴를 다시 검증한다. 시스템 메뉴의 키는 설정에 고정으로 표시하고 충돌 검사에 포함한다. 본문 전용 별칭과 한글 조합, Return, Esc, Tab처럼 입력 위치에 따라 의미가 달라지는 키는 해당 입력기가 처리한다.
5. [단축키 표](../apps/desktop/Sources/Workspace/Settings/Shortcuts)는 [규칙 모델](../apps/desktop/Sources/Commands/CommandBindings.swift)에 변경을 제출한다. 명령 ID 하나에 여러 행이 있을 수 있으므로 편집할 때는 키와 조건, 출처까지 확인한다. [사용자 규칙과 기본 키 제거 항목](../apps/desktop/Sources/Commands/ShortcutRule.swift)은 순서를 보존하는 바이너리 속성 목록으로 `r6.commandBindings.v3`에 저장한다. 이전 버전의 설정은 읽어서 복원하고, 표에서 변경 사항을 저장할 때 v1과 v2 항목을 제거한다.
6. [키 해석기](../apps/desktop/Sources/Commands/ShortcutResolver.swift)는 조건 없는 단일 키 중 다른 규칙과 첫 키를 공유하지 않는 하나만 AppKit 메뉴에 맡긴다. 나머지는 [창별 입력 처리](../apps/desktop/Sources/Commands/CommandChord.swift)에서 [현재 창의 조건](../apps/desktop/Sources/Commands/ShortcutContext.swift)을 사용자 규칙 끝부터 평가한다. 두 번째 키를 받을 때는 조건, 선택, 규칙 버전과 실행 대상을 다시 확인한다. 조건 키 추가 시 `CommandWhen.keys`와 창에서 제공하는 값을 함께 갱신한다.
7. [명령 정의 검사](../apps/desktop/Tests/Commands/CommandDefinitionChecks.swift)에 공유 정의를 추가하고 해당 파일을 [비UI 검사 빌드](../Tests/DesktopCommands/run.sh)에 포함한다. `./script/test.sh --no-ui`는 값의 중복, 변경·해제·복원, 충돌 복구와 검색을 검사하고 네이티브 검사 프로그램을 컴파일한다. 실제 로컬·동기화 메뉴와 모듈 등록은 [주 메뉴 검사](../apps/desktop/Tests/Commands/MainMenuChecks.swift)에서 대조한다.

## 파일을 나눌 때

- 한 번에 한 가지 책임을 옮긴다. `Part1`, `Part2`처럼 순서로 이름을 붙이거나 여러 기능을 `Utils`에 모으지 않는다.
- 상태를 바꿀 수 있는 범위를 좁게 유지한다. 예를 들어 편집기의 행과 화면 위치를 함께 갱신할 때는 기존 갱신 경로를 거친다. 줄 수를 줄이려고 검증, 오류 처리, 주석을 없애거나 여러 문장을 한 줄에 합치지 않는다.
- 데스크톱 빌드와 검사는 Swift 하위 폴더를 자동으로 읽는다. 같은 실행 파일에 포함되는 Swift 파일 이름은 폴더가 달라도 겹치지 않게 한다. `Tests/EditingAudit`는 자체 진입점을 가진 별도 실행 파일이다.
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
