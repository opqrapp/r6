# r6 코드 구성 원칙

## 기능을 추가할 때

1. 호출하는 코드와 테스트를 먼저 읽는다. 기존 파일의 역할을 한 문장으로 설명하고, 새 동작도 그 역할에 속하는지 확인한다.
2. 관련 파일이 둘 이상이면 기능 이름으로 폴더를 만든다. 하나로 충분하면 파일 하나로 시작한다. 테스트는 해당 제품의 `Tests`에서 같은 기능을 찾을 수 있게 배치한다.
3. 서로 다른 이유로 바뀌는 코드를 분리한다. 예를 들어 사이드바의 트리 선택은 `Workspace/Sidebar/WorkspaceSidebar.swift`에서, 셀의 모양은 같은 폴더의 `SidebarCell.swift`에서 다룬다.
4. 기능 안에서만 쓰는 타입과 도우미는 그 기능에 둔다. 여러 제품이 공유하는 개요 규칙은 `packages/outline`에서, Swift 연결은 `packages/outline-swift`에서 관리한다.

## 데스크톱 코드에서 시작할 곳

| 변경하려는 동작 | 구현 | 검사 |
| --- | --- | --- |
| 한글 조합과 선택 위치 복원 | [입력 조합](../apps/desktop/Sources/Editor/Composition.swift), [선택 범위](../apps/desktop/Sources/Editor/Selection.swift) | [입력 검사](../apps/desktop/Tests/EditingAudit/InputChecks.swift) |
| 행 이동과 접기 | [행 편집](../apps/desktop/Sources/Editor/RowEditing.swift), [표시할 가지](../apps/desktop/Sources/Editor/BranchVisibility.swift) | [편집기 검사](../apps/desktop/Tests/Editor) |
| 사이드바 분할과 아이콘 이동 | [상태바 아이콘](../apps/desktop/Sources/Workspace/Navigation/NavigationRail.swift), [사이드바 배치와 드래그](../apps/desktop/Sources/Workspace/Navigation/Dock) | [배치 복원·드래그·본문 분리 검사](../apps/desktop/Tests/Workspace/Navigation) |
| 즐겨찾기 | [사이드바 탐색](../apps/desktop/Sources/Workspace/Navigation) | [목록 검사](../apps/desktop/Tests/Workspace/WorkspaceNavigationChecks.swift), [창 검사](../apps/desktop/Tests/Workspace/WorkspaceNavigationWindowChecks.swift) |
| 전체 워크스페이스 찾기 | [검색·미리 보기와 이동](../apps/desktop/Sources/Workspace/Find), [찾기 패널](../apps/desktop/Sources/Workspace/Navigation/FindPanel.swift), [서버 텍스트 조회](../apps/server/search_text.go) | [찾기 검사](../apps/desktop/Tests/Workspace/Find), [패널 검사](../apps/desktop/Tests/Workspace/WorkspaceFindPanelChecks.swift), [서버 검사](../apps/server/search_text_test.go) |
| 탐색기와 워크스페이스 저장 | [사이드바](../apps/desktop/Sources/Workspace/Sidebar), [저장소](../apps/desktop/Sources/Workspace/Store) | [워크스페이스 검사](../apps/desktop/Tests/Workspace) |
| 조직 관리와 멤버 권한 | [조직 패널과 계정 API](../apps/desktop/Sources/Workspace/Organizations), [서버 멤버십](../apps/server/internal/catalog/membership.go) | [패널 검사](../apps/desktop/Tests/Workspace/Organizations), [조직 권한 검사](../apps/server/organization_access_test.go) |
| 선택 댓글과 멘션 | [인용 위치와 강조](../apps/desktop/Sources/Editor/Comments), [댓글 패널과 동기화](../apps/desktop/Sources/Workspace/Comments), [서버 댓글 이력](../apps/server/internal/comments) | [인용 검사](../apps/desktop/Tests/Editor/CommentAnchorChecks.swift), [대화와 공유 검사](../apps/desktop/Tests/Workspace/Comments) |
| 댓글로 아웃라인과 파일 편집 | [변경안 검토](../apps/desktop/Sources/Workspace/Comments/UI/CommentAgentActivity.swift), [모델 도구](../apps/server/internal/agents/edits.go), [변경안 생성](../apps/server/agent_plan.go), [승인과 저장](../apps/server/agent_decision.go) | [댓글 전송과 변경안](../apps/desktop/Tests/Workspace/Comments/CommentAgentProposalChecks.swift), [승인 후 동기화](../apps/server/agent_decision_test.go), [권한 변경과 충돌](../apps/server/agent_protection_test.go) |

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
