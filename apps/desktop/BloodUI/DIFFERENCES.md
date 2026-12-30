# main과 Blood UI의 차이 추적

비교 기준은 로컬 main `69264ddd7b789a46368bc996fedd499e1eeb0915`이다. [기능 대조표](PARITY.md)와 함께 본다. 아래 표에서 **검사 통과**는 해당 동작의 회귀 검사를 뜻한다. 실제 기기나 동기화 계정이 필요한 검사는 따로 기록한다.

## 실제 Mac에서 같은 동작을 실행한 결과

[실제 창 비교 38쌍](../../../dist/mac-comparison/index.html)에서 원본 PNG를 나란히 보거나 비교선을 움직일 수 있다. 이 중 13개 장면에는 수정 전 Blood 캡처도 있다. [측정값](../../../dist/mac-comparison/metrics.json)은 전체 창을 sRGB로 변환한 다음 같은 위치의 채널별 절대 차이를 평균한 값이다. 범위는 0~255다. 기능 일치율을 뜻하지 않는다.

main과 Blood를 별도 체크아웃에서 빌드해 각각 새 개인 작업 공간을 사용했다. 창 크기는 1,000 × 690pt, 캡처는 2,000 × 1,380px다. macOS 메뉴, 키 이벤트, 실제 마우스 클릭과 드래그로 조작했다. 화면은 각 단계에서 창 단위로 촬영했다. 커서 깜박임과 창 활성 상태가 다를 수 있다. 한글은 유니코드 키 이벤트로 입력했다.

| 장면과 조작 | 확인한 동작 | 남은 차이 또는 확인 범위 |
| --- | --- | --- |
| [첫 실행](../../../dist/mac-comparison/index.html#m-initial)과 [본문 편집](../../../dist/mac-comparison/index.html#m-done) | [AppKit 시작 처리](Native/App.m)에서 빈 파일 생성 경고를 없앴다. 탐색기, 초기 미리보기 탭, 계정, 여섯 개의 도구 위치를 맞췄다. 같은 본문의 다섯 행 중심은 두 앱 모두 88.25, 118, 148, 178, 208pt다. | 최종 창 전체 평균 차이 0.288. 시스템 아이콘의 명도, 커서와 가장자리 차이가 남는다. |
| [개요 선택](../../../dist/mac-comparison/index.html#m-branch)과 [야간 집필](../../../dist/mac-comparison/index.html#m-night2) | [Metal](Metal/HGCanvas.m) 채우기에서 알파를 반영하고 [선택 배경](Components/theme.blood)을 같은 색공간으로 맞췄다. ⌘,를 두 번 눌러도 설정에 머문다. 방향키로 이동하고 Return으로 전환하고 Esc로 닫았다. | 기본 다크 모드와 야간 집필을 비교했다. 고대비, 동작 줄이기, 다른 시스템 강조 색은 별도 확인 대상이다. |
| [드래그](../../../dist/mac-comparison/index.html#m-drag2)와 [탭 분리](../../../dist/mac-comparison/index.html#m-detached2) | 같은 세 탭에서 마지막 탭을 첫 칸으로 옮겼다. 메뉴로 새 창을 열면 두 앱 모두 원래 창의 좌상단에서 오른쪽 325pt, 아래 51pt에 열린다. 드래그로 놓을 때는 포인터 좌표를 쓴다. | main에서 한 번 더 끌어 같은 순서를 확인했다. 다른 모니터로 드래그하는 경우와 애니메이션의 모든 중간 프레임은 검증하지 않았다. |
| [두 창을 열고 종료한 뒤 다시 시작](../../../dist/mac-comparison/index.html#m-start3) | 단일 창의 여러 탭과 두 창을 구분했다. 두 창에서는 분리한 창의 문서가 복원됐다. [복원 코드](Scene/window_archive.blood)는 합친 기록을 보존하고 원래 창의 일반 탭은 ⇧⌘T로 복구할 수 있게 했다. | 평균 차이 11.026 → 0.290. main은 재시작 직후 ⇧⌘T로 해당 탭이 다시 열리지 않았다. Blood는 복구를 허용한다. 원래 창에 초안이나 일반 탭 13개 이상이 있거나 창이 세 개 이상이면 기존 통합 복원 경로를 유지한다. |
| [명령 팔레트](../../../dist/mac-comparison/index.html#m-cmd2) | [명령 목록](Shell/palette.blood)에서 사용할 수 없는 이미지·링크 동작과 팔레트 자체를 걸렀다. ‘분할’ 입력 시 네 방향과 선택 순서가 같다. | 초기 팔레트 평균 차이 2.327 → 1.141. 모든 권한별 명령 활성 조건을 실행해서 비교한 범위는 아니다. |
| [단축키 변경](../../../dist/mac-comparison/index.html#m-conflict) | 키보드 단축키 보기 → pane. → ↓ → Return → ⌘K. ‘다음 일치 찾기’ 충돌과 저장 비활성화, 다른 창으로 전환한 뒤 기록 정지를 확인했다. 설정은 저장하지 않았다. | 선택 행 평균 차이 2.275 → 1.664. [표 포커스](Shell/shortcut_table.blood)를 1pt로 맞췄다. main의 AppKit 시트와 Blood 내부 패널은 창 제어 버튼, 비활성 문구와 배경이 다르다. |
| [검색 예시](../../../dist/mac-comparison/index.html#m-findFinal) | 검색 예시 열기 → ↓ 두 번 → Return → 오른쪽 분할 → 아래 분할 → 개발 노트 클릭. 이전 선택과 현재 검색어가 독립적으로 표시된다. 한글 미리보기 제목은 기울여 표시하고 확정하면 세운다. | 짧은 경로의 말줄임 및 작은 아이콘이 다르다. 예시는 main에서 같은 프로세스의 별도 창, Blood에서 별도 프로세스로 열린다. |

## 창과 탭을 재현한 결과

기존 앱의 [Swift 배치 코드](../Sources/Workspace/Panes/Layout)를 직접 컴파일한다. [비교용 입력 생성기](Tests/PaneParity/main.swift)가 세 번 분할하는 방향 조합 64개를 실행하고 [Blood 검사](Tests/PaneParity/layout.blood)가 같은 순서로 조작한다. 화면에 보이는 패널 순서, 교환 후 확대와 선택, 각 탭을 닫은 뒤의 선택, 네 방향 이웃을 대조한다. 이 검사에서 분할 순서와 패널 목록 순서가 다를 때 메뉴 번호가 바뀌는 문제를 찾았다.

[14단계 캡처](../../../dist/comparison/panes/index.html)는 임시 SQLite 저장소, Blood 앱의 명령 처리기와 Metal 출력으로 만들었다. 1번과 3번의 PNG는 바이트 단위로 일치했다. 10번은 같은 프로세스에서 편집기를 새로 만들어 저장소를 다시 읽었다. 11~14번은 포커스 이벤트를 전달했다. 실제 창 전환과 재실행은 위의 Mac 비교에서 따로 다뤘다.

| 재현 순서 | 변경 사항 | 확인한 범위 |
| --- | --- | --- |
| 세 패널에 같은 문서를 두 번 열고 한 탭을 닫은 뒤 ⇧⌘T를 누른다. | [닫은 탭](Scene/closed_tabs.blood)에서 원래 순번, 형제 패널, 분할 비율, 확대와 편집 위치를 기억한다. 자리가 부족하면 현재 패널에 연다. | [탭 검사](Scene/closed_tab_tests.blood)와 캡처 1~5번. 마지막 탭은 창 닫기 처리로 보낸다. |
| 창을 분리하고 각 창을 분할한 뒤 배치를 저장한다. | [main의 배치 복원](../Sources/Workspace/Panes/Layout/PaneLayoutRestore.swift)처럼 맨 앞 창의 배치를 먼저 두고 나머지 창의 분할 구조를 옆에 잇는다. | [창 검사](Scene/window_tests.blood)와 캡처 8~10번에서 5개 패널, 7개 탭과 활성 탭을 확인했다. |
| 한 문서를 여러 탭에서 다른 위치로 스크롤한 뒤 다시 연다. | [위치 기록](Scene/pane_locations.blood)에 선택, 스크롤, 접기, 집중과 완료 숨김 상태를 탭별로 담는다. 문서 식별자와 저장 버전을 확인한다. | [배치 검사](Scene/pane_location_tests.blood)와 [저장소 검사](Tests/PaneLocationChecks.swift)에서 삭제·변경된 문서의 위치를 다른 문서에 적용하지 않는지 확인했다. |
| 개인 초안의 마지막 탭을 닫고 취소한다. ⌘S로 저장한 뒤 다시 연다. | [직접 저장](Services/DesktopPrivateTabs.swift)과 자동 저장을 구분한다. [닫기 확인](Scene/draft_close.blood) 후에 탭과 문서 상태를 다시 확인한다. | [통합 검사](Tests/WorkspaceDriver.m)에서 임시 저장소로 취소, 잘못된 응답, 삭제 확정과 저장한 문서 다시 읽기를 실행했다. |
| C를 편집하다 비활성 A의 문서를 B로 끌고 검토를 취소한다. | [전송 계획](Services/TransferContext.swift)을 준비할 때 A로 전환하지 않는다. [다른 창의 탐색기](Scene/explorer_windows.blood)에서 ⌥와 임시 펼침을 다시 계산한다. | [비활성 전송 검사](Tests/InactiveTransferChecks.swift)와 [창 사이 드롭 검사](Scene/explorer_windows_tests.blood)에서 선택 유지, 권한 변경, 대상 소멸과 취소를 확인했다. |
| 단축키에서 `pane.`을 검색하고 ↓를 누른다. 키를 기록하다 다른 창으로 이동한 뒤 돌아온다. | [행 높이](Shell/shortcut_table.blood)와 선택 범위에 명령 ID를 반영한다. [키 기록](Scene/shortcut_drafts.blood)은 다시 기록을 누를 때까지 멈춘다. 두 키를 입력한 뒤 ⇧Tab으로 조건을 편집한다. | [키 입력 검사](Scene/shortcut_rows_tests.blood)와 캡처 6~7, 11~14번. 멈춘 상태에서 X와 Return을 보내도 첫 키가 유지된다. |

## 탐색기와 설정에서 줄인 차이

| 재현 순서 | main에서 확인한 동작 | Blood에서 확인한 범위 |
| --- | --- | --- |
| 조직을 펼치고 다른 공간을 열었다 접는다. | [사이드바](../Sources/Workspace/Sidebar/WorkspaceSidebar.swift)는 현재 문서와 미리보기의 선택을 구분한다. | [트리](Shell/space_tree_tests.blood)와 [서비스](Tests/DesktopSpaceChecks.swift) 검사 통과. 같은 숫자 ID, 빈 조직, 창별 취소, 실패 후 재시도를 구분한다. |
| 문서·폴더·파일을 한 번 또는 두 번 클릭한다. | [활성화](../Sources/Workspace/Sidebar/WorkspaceSidebar.swift)는 문서 미리보기와 고정, 폴더 펼침과 파일 열기를 구분한다. | [목록](Scene/list_pointer.blood)과 [키보드](Scene/explorer_keys_tests.blood)에서 분기한다. 파일은 한 번 눌러 선택하고 Return이나 더블클릭으로 연다. |
| 방향키로 이동하고 ⇧로 확장한다. Space와 Return으로 같은 문서를 연다. | [키보드](../Sources/Workspace/Sidebar/SidebarOutline.swift)에서 ←는 접기·부모 이동, →는 펼치기·첫 자식 이동이다. | [탐색](Shell/space_navigation.blood) 검사 통과. Space는 탐색기 포커스를 유지한다. Return은 편집기로 이동한다. |
| 다른 공간의 항목에서 우클릭·더보기·⌥↓를 사용한다. | [컨텍스트 메뉴](../Sources/Workspace/Sidebar/WorkspaceSidebarMenus.swift)는 항목 종류와 권한에 따라 달라진다. | [메뉴 검사](Scene/space_menu_tests.blood) 통과. 새 문서·폴더, 이름 변경, 이동, 파일 추가·교체, 가져오기는 해당 공간의 항목을 다시 확인한 뒤 편집기나 파일 선택기로 연결한다. |
| 같은 공간에서 여러 항목을 끌거나 ⌥를 누른다. | [드래그 해석](../Sources/Workspace/Sidebar/SidebarFileDrag.swift)과 [드롭 검증](../Sources/Workspace/Sidebar/WorkspaceSidebarDrop.swift)에서 한 항목 이동만 허용한다. | [검사](Scene/list_pointer_tests.blood) 통과. 같은 부모, 중복 이름, 자손으로 이동을 막는다. 본문에는 활성 공간의 문서 하나만 놓을 수 있다. |
| 다른 공간의 폴더 또는 파일 위로 문서 두 개를 끌고 ⌥를 바꾼다. | 폴더 또는 해당 파일의 부모가 목적지다. ⌥로 복사, 기본은 이동이다. | [교차 드롭 검사](Scene/space_drop_tests.blood)와 예제 캡처에서 확인했다. 700ms 뒤 임시로 펼친 폴더는 취소할 때 원래대로 돌아간다. |
| 이동·복사 검토에서 Esc 또는 취소 버튼을 누른다. | [main 시트](../Sources/Workspace/Transfers/TransferSheet.swift)는 대상과 범위, 영향, 선택한 항목을 구분한다. | [Blood 시트](Components/transfer_sheet.blood)는 폭 428pt, 일반 행 29pt, 경고 32pt, 목록 높이 상한 232pt다. [시트 검사](Components/transfer_sheet_tests.blood)와 로컬 예제에서 원래 탭과 선택을 확인했다. |
| 비활성 패널 제목을 우클릭하고 긴 제목을 찾는다. | [패널 헤더](../Sources/Workspace/Panes/UI/PaneHeader.swift)에서 메뉴와 핀치가 시작된다. | [메뉴·핀치 검사](Scene/pane_menu_events_tests.blood) 통과. 긴 이름을 줄이고 전체 접근성 이름을 보존한다. 하위 메뉴로 대각선 이동, 문자 검색, Esc 포커스 복귀, 확대·복원 임계값을 검사한다. |
| 입력 치환에서 기본 규칙을 바꾸고 직접 만든 규칙을 삭제한 뒤 취소한다. | [입력 치환](../Sources/Workspace/Settings/InputReplacementSettings.swift)은 기본 규칙의 입력 열을 보호한다. 결과는 변경할 수 있다. | [규칙 검사](Shell/replacement_list_tests.blood) 통과. 사용자 규칙만 삭제할 수 있다. 삭제는 저장할 때 반영하고 취소하면 이전 설정을 유지한다. |

## 앞선 오프스크린 화면 비교 기록

같은 예제를 2배율로 렌더링했다. AppKit의 개별 설정 창과 Blood의 해당 영역을 맞춘 뒤 sRGB의 세 채널에서 픽셀별 절대 차이를 평균했다. 값이 작을수록 같은 색에 가깝다. 이 값은 사용성이나 기능 일치율을 나타내지 않는다.

| 설정 | 비교 영역 | 조정 전 | 조정 후 |
| --- | --- | ---: | ---: |
| 키보드 단축키 | 800 × 540pt | 4.121 | 1.539 |
| 단축키 변경 | 800 × 540pt | 2.952 | 0.796 |
| 입력 치환 | 396 × 384pt | 3.802 | 2.085 |
| 글꼴 | 292 × 168pt | 2.890 | 1.619 |

[단축키 창](Shell/shortcut_list.blood)의 제목, 키캡 간격, 상태 안내를 맞추고 [편집 창](Shell/shortcut_editor.blood)의 조건 표시를 고정폭으로 바꿨다. [버튼 레이블](Components/overlays.blood)의 기준선을 조절하면서 클릭 범위는 유지했다.

단축키 표의 직전 측정값은 1.396이었다. [main 단축키 창](../Sources/Workspace/Settings/Shortcuts/ShortcutSettings.swift)이 열릴 때 검색창으로 포커스를 보내므로 Blood도 즉시 검색할 수 있게 했다. 키캡 너비는 시스템 글꼴로 실측한다. 기존 main 캡처에는 활성 검색창의 삽입점이 없어 포커스가 있는 화면과 픽셀 차이가 남는다.

## 남은 차이와 다음 검사

| 우선순위 | 재현할 동작 | 현재 한계와 완료 기준 |
| --- | --- | --- |
| 높음 | 두 창에서 비활성 공간 사이로 드래그하고 ⌥를 전환한다. | 실제 창을 넘을 때 커서와 임시 펼침이 따라오는지, 취소 뒤 원래 창의 조합·탭·스크롤이 유지되는지 확인한다. |
| 높음 | 전송·비공개 초안 닫기 도중 권한이나 파일명이 바뀐다. | 로컬 저장소와 모의 계정으로 검사했다. 실제 서버 응답의 도착 순서, 승인 대기 취소와 다른 기기의 수정은 미검증이다. |
| 높음 | 다른 공간으로 이동한 뒤 여러 창을 연 채 종료하고 다시 시작한다. | 같은 개인 공간의 두 창을 확인했다. 서로 다른 공간, 창 세 개 이상, 최대 탭 수와 다른 화면 크기는 추가로 확인한다. 제목 없는 개요 파일의 첫 저장 전 비정상 종료 복구는 지원하지 않는다. |
| 중간 | 조직 헤더와 비활성 문서의 메뉴를 역할별로 비교한다. | 조직 관리 메뉴, 비활성 항목 즐겨찾기와 클립보드 경로가 남아 있다. 범위 선택은 공간 경계에서 다시 시작한다. |
| 중간 | 긴 전송 목록과 승인 대기 시트를 트랙패드로 움직인다. | 현재 행 단위 스크롤을 쓴다. 링크 포함·제외 선택은 별도 행에 나타난다. 승인 대기 중 요청 취소와 시스템 관성 스크롤을 별도 확인해야 한다. |
| 중간 | 충돌 안내에서 같은 단축키 보기로 이동하고 다른 창에서도 규칙을 수정한다. | 저장 전 충돌 표시와 앱 전환 시 일시 정지를 확인했다. 동시에 편집한 초안과 규칙이 갱신되는 순서는 추가로 확인한다. |
| 기기 확인 | 실제 두벌식과 한자 후보창, VoiceOver, 트랙패드 핀치, 다른 배율의 모니터를 사용한다. | 오프스크린 캡처에 시스템 커서와 후보창은 없다. Blood 메뉴는 앱 창의 경계 안에서 열린다. 실제 장치의 키 반복·대각선 이동·포커스 복원은 수동 확인 대상이다. |

## 다시 확인하는 방법

- 저장소 루트에서 `fnox exec -- ./script/test.sh --no-ui`로 Blood와 Swift 서비스, SQLite와 편집기 통합 검사를 실행한다.
- 로컬 비교 결과가 있는 경우 [화면 비교](../../../dist/comparison/index.html), [설정 조정 전후](../../../dist/comparison/settings/index.html), [동작 재생](../../../dist/comparison/motion/index.html), [공간 전송 예제](../../../dist/comparison/spaces/index.html)를 연다. 캡처는 빌드 결과에만 포함된다.
- 공간 전송 예제는 임시 로컬 저장소 두 개와 모의 계정 응답으로 구성했다. Blood의 포인터 처리와 Metal 렌더링, Swift 전송 계획을 사용했다. 이동과 복사 모두 확정 전에 취소했다.
