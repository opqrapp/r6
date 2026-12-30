# 기존 R6 데스크톱과 Blood UI 기능 대조

비교 기준은 같은 체크아웃의 [기존 메뉴](../Sources/Commands/MainMenu.swift), [편집기 명령](../Sources/Editor/EditorCommandModule.swift), [탭 및 패널 명령](../Sources/Workspace/Panes/UI/PaneCommands.swift)과 각 명령의 실행 함수다. 아래 표는 코드에서 실행 경로를 확인한 범위다. 모든 입력 순서나 최종 화면의 동일성까지 판정할 수 있는 범위는 마지막 두 절에 구분했다.

[차이 추적표](DIFFERENCES.md)에는 재현 순서, 확인한 범위와 남아 있는 차이를 정리했다. 같은 동작을 다시 확인할 때는 표에 적힌 main 코드와 회귀 검사를 함께 본다.

[Mac 실사용 비교](../../../dist/mac-comparison/index.html)에서 두 개발 앱의 실제 창, 단축키 충돌과 창 전환, 검색 예시, 분할 및 두 창 재시작을 대조할 수 있다. 실제 재실행과 메뉴로 분리한 창의 위치는 [실측 결과](DIFFERENCES.md)를 기준으로 한다.

## 명령 경로

메뉴는 [Objective-C 메뉴](Native/Menu.m)에서, 단축키는 [키 이벤트](Native/KeyBindings.m)에서 시작한다. [Blood 명령 팔레트](Shell/palette.blood)와 [단축키 정의](Shell/bindings.blood)에서 같은 동작 번호와 인수를 사용한다. [기존 명령 ID](Services/ShortcutModels.swift)를 이용해 사용자 정의 키와 조건식을 해석한다. 실제 문서 변경은 [명령 처리](Scene/desktop_commands.blood)를 거친다.

| 기존 기능 | Blood UI에서 찾는 곳 | 대조 근거와 비UI 검사 |
| --- | --- | --- |
| UI 컴포넌트와 테마 | 보기 메뉴나 명령 팔레트에서 둘러보기를 연다. 실제 작업 창의 테마는 보기 메뉴나 설정에서 지정한다. | [예시와 조작법](Components/README.md) · [격리와 접근성 검사](Tests/ControlDriver.m) |
| 한글 조합, 선택과 실행 취소 | 본문과 인라인 입력칸에서 조합 중인 문자열을 덮어쓰고 확정하거나 취소한다. 확정 전에는 이력에 들어가지 않는다. | [기존 조합](../Sources/Editor/Composition.swift) · [조합 상태](Core/composition.blood) · [이력](Core/history.blood) · [입력 검사](Core/input_tests.blood) |
| 단어, 문장, 문단, 가지 선택 | 선택 메뉴에서 ⌃W, ⌃S, ⇧⌘L, ⇧⌘B를 쓴다. ⌥⌘↑와 ⌥⌘↓로 확장·축소한다. | [기존 선택](../Sources/Editor/SelectionCommands.swift) · [Blood 범위 계산](Editor/selection_size.blood) · [언어 경계](Native/Measure.m) · [선택 검사](Editor/selection_size_tests.blood) |
| 개요와 행 편집 | Esc로 개요 모드를 전환한다. ⌘Return으로 새 행, ⇧⌘Return으로 자식 행, ⇧⌘D로 복제, ⇧⌘K로 삭제한다. ⌃⌘ 방향키로 들여쓰기와 순서를 바꾼다. | [기존 행 명령](../Sources/Editor/RowMenuCommands.swift) · [행 삽입](Editor/rows.blood) · [여러 가지 편집](Editor/branch_edit.blood) · [회귀 검사](Editor/branch_tests.blood) |
| 접기와 집중 | ⌘9로 접고 개요 메뉴에서 펼친다. ⌥⌘9와 ⌥⌘0은 하위 가지까지 바꾼다. ⌘0은 본문 크기를 100%로 되돌린다. ⌥⌘→로 집중하고 ⌥⌘←로 이전 집중 위치를 복구한다. | [기존 가지 명령](../Sources/Editor/BranchMenuCommands.swift) · [탐색](Editor/navigation.blood) · [경로](Scene/breadcrumbs.blood) |
| 완료된 항목 숨기기 | 보기 메뉴나 활성 패널의 체크 아이콘으로 전환한다. 완료된 조상 아래의 가지를 함께 숨기며 숨겨진 행이 삭제되거나 복사되지 않도록 보호한다. 탭별 표시 상태를 복원한다. 체크박스를 누르면 즉시 저장 대상에 반영하고 표시만 625ms 지연한다. | [기존 패널](../Sources/Workspace/Panes/UI/PaneCompletedRows.swift) · [필터](Editor/completed.blood) · [지연과 입력 보호](Editor/completion_delay.blood) · [탭 상태](Scene/tab_views.blood) · [조합, 복사, Markdown, 이력 및 탭 검사](Editor/completed_tests.blood) |
| 즐겨찾기와 문서 간 가지 이동 | 개요 메뉴에서 현재 가지를 즐겨찾기에 등록한다. 문서와 가지를 섞어서 끌거나 우클릭과 ⌥↓로 이동 메뉴를 연다. 이동·복사는 대상 문서를 고른 뒤 원본 문서와 가지를 다시 확인한다. | [기존 탐색](../Sources/Workspace/Navigation/WorkspaceWindowNavigation.swift) · [UUID 기반 저장](Services/BranchPins.swift) · [혼합 목록](Shell/pin_list.blood) · [순서 복원 검사](Tests/BranchPinChecks.swift) · [대상 확인](Scene/branch_menu.blood) · [문서 전송](Services/Links.swift) |
| 탭과 창 | ⌘T로 문서를 골라 새 탭을 연다. ⌃Tab과 ⇧⌃Tab으로 탭을 전환한다. ⇧⌘T로 닫은 탭의 위치와 분할을 복원한다. 창 분리, 양쪽 창에서 편집, 방문 이력을 지원한다. | [기존 새 탭](../Sources/Workspace/Panes/PaneOperations.swift) · [탭 팝업](Shell/pane_menu.blood) · [창 명령](Scene/window_commands.blood) · [창 검사](Scene/window_tests.blood) |
| 패널 분할, 방향 이동 및 크기 조절 | ⌘D로 오른쪽 분할을 연다. 윈도우 메뉴에서 방향별 초점 이동, 재배치, 크기 변경, 대상별 교환을 선택할 수 있다. | [기존 이웃 계산](../Sources/Workspace/Panes/Layout/PaneGeometry.swift) · [기존 크기 조절](../Sources/Workspace/Panes/UI/PaneResize.swift) · [분할 트리 조작](Shell/pane_directions.blood) · [기하와 선택 검사](Shell/pane_directions_tests.blood) |
| 문서 보존 | 일반 문서로 생성하며 탭을 닫아도 유지된다. | [탭 닫기](Scene/closed_tabs.blood) · [SQLite 검사](Tests/WorkspaceDriver.m) |
| 문서와 탐색기 | ⌘N과 ⌥⌘N으로 문서·폴더 이름을 입력한다. ⌃⌘S로 사이드바를 전환한다. 보기 메뉴에서 현재 문서를 탐색기에 표시한다. 파일 메뉴에서 새 개요 파일 만들기, 열기, 가져오기, 사본 저장과 내보내기를 이용한다. | [탐색기](Shell/explorer.blood) · [명령](Scene/editor_menu.blood) · [별도 파일](Scene/standalone.blood) · [파일 검사](Tests/WorkspaceDriver.m) |
| 파일 저장과 충돌 복구 | 독립 창에서 ⌘N으로 새 개요를 만든 뒤 ⌘S로 위치를 정한다. ⇧⌘S는 독립 창에서 다른 이름으로 저장하고 워크스페이스에서는 사본을 만든다. 충돌 중인 탭은 편집한 내용을 새 문서에 저장한 뒤 그 사본으로 전환한다. | [기존 저장](../Sources/Document/Document.swift) · [개요 저장](Services/Standalone.swift) · [충돌 복구](Scene/rescue.blood) · [검사](Tests/FileActionChecks.swift) |
| 서식, 코드, 치환과 키 설정 | ⌘L로 웹 링크를 편집한다. 설정에서 글꼴·모양·입력 치환과 단축키 조건을 변경한다. 코드 언어와 구문 분석기는 기존 앱과 공유한다. | [서식](Editor/formatting.blood) · [치환](Editor/replacements.blood) · [단축키 검사](Shell/bindings_tests.blood) · [조건식 검사](Tests/ShortcutServiceChecks.swift) · [구문 검사](Tests/SyntaxBridgeChecks.swift) |
| 워크스페이스 검색과 미리보기 | ⌘K로 모든 공간의 문서 제목과 본문을 검색한다. 방향키는 결과 선택만 바꾸고 Return으로 문서를 연다. ⌘F는 현재 문서의 일치 위치를 미리 보여 준다. | [기존 미리보기](../Sources/Workspace/Find/FindTabPreview.swift) · [Blood 미리보기](Scene/find_preview.blood) · [개발용 검색 예시](Services/FindExampleHost.swift) · [서비스 검사](Tests/FindPreviewChecks.swift) |
| 검색 예시 열기 | 비동기화 개발 앱의 보기 메뉴에서 연다. 새 예제마다 별도 앱 프로세스와 전용 저장소를 쓰며 ‘회의록’과 ‘검색’ 결과로 시작한다. 저장된 조건과 최근 검색어도 함께 연다. | [기존 예제](../Sources/Workspace/Find/FindExample.swift) · [별도 실행](Native/SearchExample.m) · [초기 검색](Scene/find_example.blood) · [검사](Tests/FindExampleChecks.swift) |
| 첨부와 이미지 편집 | 탐색기의 파일을 본문에 직접 첨부하거나 링크한다. 파일 교체 시 링크는 새 내용을 열고 직접 첨부한 사본은 유지한다. 이미지 너비를 끌어서 조절하며 같은 파일의 여러 위치 중 한 곳만 표시 이름, 너비와 설명을 변경한다. | [기존 이미지 편집](../Sources/Editor/Images) · [Blood 폼](Editor/attachment_form.blood) · [첨부 서비스 검사](Tests/InlinePictureChecks.swift) · [포인터 검사](Tests/InlinePictureDriver.m) |
| 동기화와 공동 작업 | 동기화 프로필의 파일 메뉴에서 동기화 설정, 즉시 동기화, 일시 정지와 재개를 사용한다. ‘서버판 따로 가져오기’는 원본을 유지하고 새 위치에 비교용 사본을 연다. 공유, 게시, 토의와 조직은 보기 메뉴에 있다. | [기존 동기화](../Sources/Workspace/SyncUI/SyncMenu.swift) · [서비스](Services/DesktopService.swift) · [서버판 사본](Services/WorkspaceRecovery.swift) · [접속자](Tests/PresenceServiceChecks.swift) · [게시](Tests/PublicationPageChecks.swift) · [공간 관리](Tests/WorkspaceAdminChecks.swift) |

## main 화면을 맞춘 기준

기준 커밋은 `69264ddd`다. 같은 검색 예제와 창 크기로 AppKit의 뷰와 Metal의 출력을 2배율로 렌더링해 비교했다. 창 장식, 실제 입력 소스의 후보창, 로그인한 다른 기기의 상태는 이 캡처에 포함되지 않는다.

| 화면 | 확인한 기준 |
| --- | --- |
| 본문과 탭 | 기본 본문 18pt, 상단 40pt, 사이드 패널 헤더 32pt, 한 줄 행 26pt, 두 줄 행 44pt, 검색 결과의 세 줄 행 62pt. 패널 제목은 13pt, 발췌는 12pt, 경로는 11pt로 표시한다. 본문에는 나눔스퀘어 네오, 컨트롤에는 시스템 서체를 사용한다. |
| 명령 검색 | 폭 548pt, 결과 하나당 32pt, 최대 아홉 줄. 현재 문서와 양쪽 패널의 위치를 유지한다. |
| 단축키 변경 | 기본 창 800×540pt, 일반 행 24pt, 명령 ID가 있는 행 40pt. 검색창에서 ↓로 표에 들어간다. 키를 기록할 때 창을 전환하면 기록을 멈추고 ⇧Tab으로 조건을 편집한다. [입력 검사](Scene/shortcut_rows_tests.blood) |
| 입력 치환과 글꼴 | 각각 396×384pt, 292×168pt의 상세 창. 치환 규칙은 저장할 때 적용하며 본문 크기와 서체가 기본값일 때 초기화 버튼을 비활성화한다. |
| 탐색기 이름 편집 | 28pt 임시 행과 24pt 입력칸에 확인과 취소 버튼을 배치한다. 메뉴와 단축키는 현재 선택을 따르고 빈 공간의 메뉴는 최상위에 만든다. 오류는 그 행에서 수정한다. [행 조작 검사](Shell/entry_name_tests.blood) |
| 탭과 패널 | [팝업](Components/pane_popup.blood)에서 새 탭, 열린 탭, 더 보기, 탭 우클릭, 패널 재배치와 하위 메뉴를 표시한다. 방향키·Return으로 선택하고 Esc와 바깥 클릭으로 취소한다. [조작 검사](Shell/pane_menu_tests.blood) |
| 로그인 | 424×262pt의 [로그인 화면](Scene/login.blood)에서 계정 선택, 취소, 재시도와 로그아웃 대기를 표시한다. [진행 표시기](Scene/login_progress.blood)는 동작 줄이기를 반영한다. [프로필 사진](Services/DesktopPortrait.swift)을 읽는 동안은 이름 첫 글자를 사용한다. |

## 애니메이션과 드래그

[시간 입력](Native/Motion.m)은 창이 보일 때 디스플레이의 갱신 시각을 전달한다. 앱의 편집기 동작 설정을 끄거나 macOS에서 동작 줄이기를 켜면 중간 프레임을 생략한다. [Blood의 표시 상태](Editor/motion.blood)는 창마다 따로 보관한다. 이동 중에도 한글 후보창과 접근성 범위는 실제 편집 위치를 사용한다. 아래 시간은 화면 녹화에서 측정한 지연 시간이 아니라 코드에 지정한 값이다.

| 동작 | 기준과 확인 방법 |
| --- | --- |
| 삽입점 | [main](../Sources/Editor/CaretMotion.swift)과 [Blood](Editor/caret_motion.blood)에서 클릭한 지 100ms 뒤 높이가 120%가 된다. 70ms 유지한 뒤 130ms 동안 원래 크기로 돌아간다. 입력은 55ms, 연속 입력은 42ms다. 조합 중이거나 입력 도중 줄이 바뀌면 시각 이동을 멈춘다. |
| 행과 가지 | [main](../Sources/Editor/RowMotion.swift)의 시간과 가속 곡선을 [행별 위치](Editor/row_motion.blood)에 적용한다. 줄바꿈 155ms, 접기와 이동 190ms, 집중 330ms다. 연속 동작은 줄바꿈 105ms, 나머지는 135ms를 쓴다. [중간 위치 및 취소 검사](Editor/motion_tests.blood) |
| 완료한 가지 | [main의 완료 처리](../Sources/Editor/Completion/CompletionMotion.swift)처럼 체크한 가지는 80ms 동안 흐리게 한다. 40ms 뒤부터 아래 행이 150ms 동안 올라온다. [표시 중인 체크박스](Editor/row_presentation.blood)를 구분해 바로 아래 행에 클릭이 전달되지 않도록 한다. |
| 최근 행 서식 | [서식 단추](Editor/format_motion.blood)는 최근 항목 영역 안에서만 160ms 동안 움직인다. 이웃 단추와 클릭 위치는 움직이지 않는다. [서식 검사](Editor/selection_tools_tests.blood) |
| 텍스트와 행 드래그 | 더블클릭 후에는 단어, 트리플클릭 후에는 문단을 기준으로 [선택을 확장](Scene/text_drag.blood)한다. [행 손잡이](Scene/row_drag.blood)는 8pt부터 이동하고 위아래 24pt 안에서는 초당 30회 자동 스크롤한다. ⌥는 복사, Control은 놓기 금지, Esc는 취소다. [선택과 이력 검사](Editor/row_drop_tests.blood) |
| 탭과 패널 | [탭](Scene/tab_drag.blood)을 4pt 이상 끌어 탭 사이에 끼우거나 패널 가장자리에 분할한다. 다른 창은 탭 막대에서만 받는다. 창 밖에서는 [Blood로 그린 축소판](Scene/tab_thumbnail.blood)을 [별도 패널](Native/TabPreview.m)에서 130ms 동안 펼친다. [패널](Scene/pane_drag.blood)을 다른 패널 중앙에 놓으면 교환한다. [탭 검사](Scene/tab_drag_tests.blood) · [패널 검사](Scene/pane_drag_tests.blood) |
| 탐색기와 즐겨찾기 | [목록](Scene/list_pointer.blood)은 4pt부터 드래그한다. 접힌 대상 컬렉션에 700ms 머무르면 임시로 펼친다. 컬렉션, 삽입선, 선택 개수와 가능 여부를 표시한다. 놓기 직전에 원래 항목과 대상을 다시 확인한다. [목록 검사](Scene/list_pointer_tests.blood) |

## 추가 동작과 알려진 차이

- 로컬 기본 단축키는 main에 등록된 명령 77개와 고정 키 14개로 구성된다. Blood 전용 명령은 이름으로 검색하거나 추가 작업에서 ‘Blood 추가 명령 보기’를 선택한다. 사용자가 직접 지정한 규칙은 기본 목록에서도 확인할 수 있다.

- 새 개요 파일은 첫 저장 전까지 메모리에서 편집한다. 제목이 없는 파일의 비정상 종료 후 복구는 지원하지 않는다. 개발 앱은 외부 개요의 원본을 보호하고 저장 후 전용 사본에서 편집을 이어 간다.
- 검색 예시는 원본과 같은 일곱 문서를 매번 새로 만든다. 계정, 동기화, 사용자 설정, 일반 파일 열기 및 내보내기는 차단한다. 예시에서 편집한 내용은 워크트리의 전용 `.find-example-*` 폴더에 남는다.
- [완료 처리](../Sources/Editor/Completion/CompletionDelay.swift)와 같은 625ms를 [행별로 계산](Editor/completion_delay.blood)한다. 마지막 가지는 활성 편집 영역만 [190ms 동안 흐리게 한다](Editor/completion_fade.blood). 편집·실행 취소·탭 전환은 이전 효과를 취소한다. 여러 가지의 만료 시각이 겹치면 한 번에 배치를 갱신할 수 있다.
- 기존 [즐겨찾기 목록](../Sources/Workspace/Navigation/NavigationList.swift)의 이동 메뉴는 [Blood 목록](Shell/pin_list.blood)에서 우클릭이나 ⌥↓로 연다. 기존 순서는 WorkspaceNavigation에서 읽고 구버전 Blood 문서 즐겨찾기는 한 번만 목록 끝에 추가한다.
- [공간 트리](Shell/space_tree.blood)에 문서와 파일이 함께 표시된다. 이름이나 화살표로 컬렉션을 펼치고 문서를 한 번 눌러 편집한다. [방향키](Scene/explorer_keys.blood)로 이동하고 Return으로 문서를 연다.
- [main의 드롭 규칙](../Sources/Workspace/Sidebar/SidebarFileDrag.swift)에 따라 활성 공간 안에서는 한 항목을 다른 폴더나 최상위로 옮긴다. 본문으로는 활성 공간의 문서 한 개만 끌어 열 수 있다. 다른 공간으로 보낼 때는 여러 항목을 선택하거나 ⌥로 복사할 수 있다. 클립보드 명령과 드래그는 별개다.
- [전송 검토](Components/transfer_sheet.blood)에서는 경로, 공유 범위, 항목과 원본에 미치는 영향을 표시한다. 항목을 추가하거나 제외하면 계획을 새로 계산한다. [전송 서비스](Services/TransferContext.swift)는 검토 중 원래 작업 공간을 유지하고 확정 전에 권한과 변경 내용을 다시 확인한다. [다른 창으로 끌기](Scene/explorer_windows_tests.blood)는 다른 공간의 탐색기만 대상으로 삼는다.
- 탭과 패널 메뉴는 Blood가 직접 그린다. 긴 제목의 생략 위치와 시스템 메뉴의 표시 효과는 다를 수 있다. 패널 머리에서 두 손가락을 벌리거나 오므리면 확대 또는 복원한다. [배치 복원](Scene/window_archive.blood)에서는 앞 창의 분할을 먼저 놓고 나머지 창의 분할을 옆에 붙인다. [기존 앱과 비교](Tests/PaneParity/main.swift)할 때 연속 분할 64가지에 대해 순서와 포커스를 검사한다. 최대 16개 창과 총 128개 탭을 지원한다.

## 실제 Mac과 계정에서 확인할 항목

- macOS의 동작 줄이기를 켰다 끄면서 접기, 집중, 길게 누른 방향키와 체크박스를 비교한다. 실제 포인터로 행을 창 가장자리에 고정하고 ⌥를 누르거나 떼면서 삽입선과 자동 스크롤을 확인한다.
- 두 창을 서로 다른 배율의 디스플레이에 놓고 탭을 다른 창의 탭 막대와 창 밖에 번갈아 놓는다. ⎋를 누르거나 포커스를 옮겼을 때 미리보기가 사라지는지 확인한다.
- macOS 두벌식에서 받침을 지우고 한자 후보창으로 변환한다. 조합 도중 Return, Esc와 단축키가 편집 명령을 중복 실행하지 않는지 확인한다. 기존 TextKit 단어 선택과 Foundation 단어 열거가 공백, 문장부호, 한글과 이모지가 섞인 행에서 같은 범위를 선택하는지도 비교한다.
- 한 문서를 둘로 분할해 한쪽에서만 완료 항목을 숨긴다. 체크 직후 다시 해제하거나 한글로 계속 입력해 본다. 조합 확정 전에는 행이 사라지지 않는지 확인한다. 체크한 행의 자식 보호, 실행 취소, 모두 숨긴 상태에서 ‘완료된 항목 보기’, 재시작 후 필터와 포커스를 확인한다.
- 문서와 가지를 즐겨찾기에 추가한 뒤 드래그로 순서를 섞고 앱을 다시 연다. 순서를 확인한 후 다른 문서로 이동한다. 이미 열어 둔 탭과 새로 연 탭 모두에서 즐겨찾기가 올바른 행으로 이동하는지 확인한다.
- 시스템 라이트와 다크 전환, 나눔스퀘어 네오 글리프와 대체 글꼴, 고해상도 Metal 출력, VoiceOver, 여러 창의 포커스 이동, 시스템 클립보드와 Quick Look을 확인한다.
- 동기화 계정과 별도 기기에서 미저장 변경이 있는 동안의 권한 변경, 검색 대상 변경, 일시 정지와 재개, 공유·게시와 조직 작업을 확인한다. 로컬 저장소와 렌더링 대역을 쓰는 검사는 이 동작을 보증하지 않는다.
