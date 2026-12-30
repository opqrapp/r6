# r6 탐색기에서 조직과 문서를 한눈에 보기

> 탐색기 설계와 구현 · 비교 기준 r6 `ff40918` · macOS용 VS Code 1.149.0

**조직이 늘어나면 트리의 첫 단계에 행이 하나 늘어난다. 패널 수는 그대로다.** **탐색기**에는 접근할 수 있는 모든 조직을, **즐겨찾기**에는 지금 쓰는 공간에서 별표를 붙인 문서와 가지를 둔다. 두 패널을 창 양쪽에 나누거나 한쪽에 위아래로 쌓을 수 있다.

‘디자인 팀 → 제품 → 회의록 → 금요일’을 보면서 ‘개인 → 연구 노트’를 펼쳐 본다. 방향키로 ‘아이디어’까지 내려가도 금요일 회의록은 그대로다. 아이디어를 열면 그때 본문과 즐겨찾기가 바뀐다. 디자인 팀의 열린 경로는 남아 있어 돌아갈 때 다시 찾을 필요가 없다.

## VS Code에서 확인한 동작

임시 프로필에 ‘개인’과 ‘디자인 팀’ 두 폴더를 넣었다. Explorer에서 파일 트리와 Outline을 열고 Timeline은 접었다. VS Code는 [여러 루트를 한 트리에 표시](https://code.visualstudio.com/docs/editing/workspaces/multi-root-workspaces)하면서 [보기마다 위치를 조정](https://code.visualstudio.com/docs/configure/custom-layout#_drag-and-drop-views-and-panels)할 수 있다. 보기의 개수와 루트의 개수는 독립적이다.

| 시험 | 관찰 | r6에 가져올 동작 |
| --- | --- | --- |
| 다른 루트의 폴더를 클릭하고 →, ↓ | ‘연구 노트’가 펼쳐지고 ‘자료’를 거쳐 ‘아이디어.md’로 포커스가 갔다. 금요일 탭은 유지됐다. | 한 줄씩 훑는 동안 열기·저장·공간 전환을 하지 않는다. |
| ‘아이디어.md’에서 Space | 미리보기 탭이 열렸다. 키보드 포커스는 파일 행에 남았다. | 연달아 훑으려면 Space로 문서를 열고 트리에서 계속 움직인다. 문서를 두 번 누르면 임시 탭이 일반 탭으로 남는다. |
| 경계를 위로 드래그한 뒤 Outline 제목을 클릭하고 → | Outline 높이가 늘었다. 접었다 펼치자 조정했던 위치에 제목이 돌아왔다. | 접힌 상태와 마지막으로 펼쳤을 때의 높이를 따로 기억한다. |
| 파일 보기 제목 클릭 후 → | 파일 목록이 사라져도 Outline과 편집기가 남았다. 다시 열자 두 루트와 ‘제품 → 회의록’이 펼쳐져 있었다. | 패널을 접는 동작과 트리 가지를 접는 동작을 분리한다. |

제목 드래그는 시험 창에서 순서 변경까지 재현되지 않았다. [VS Code의 드롭 표시](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/workbench/browser/parts/views/viewPaneContainer.ts#L184-L215)와 [순서 변경 코드](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/workbench/browser/parts/views/viewPaneContainer.ts#L993-L1048)를 확인했다. 대상 보기의 위·아래 절반에 드롭 위치를 표시한다. [경계 더블클릭](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/workbench/browser/parts/views/viewPaneContainer.ts#L1184-L1222)은 양옆에 펼쳐진 두 보기의 높이를 균등하게 나눈다.

## 변경 전 r6가 여러 목록처럼 보였던 이유

변경 전 개발 앱의 접근성 트리에는 ‘파일 탐색기’ 하나 아래에 개인, 나의 워크스페이스, 제목 없음이 차례로 있었다. [데이터 소스](../apps/desktop/Sources/Workspace/Sidebar/WorkspaceSidebar.swift)도 이미 하나의 [NSOutlineView](../apps/desktop/Sources/Workspace/Sidebar/SidebarTree.swift)에 모든 조직, 공간, 폴더와 문서를 연결한다. 다음 세 가지를 바꾸면 이 구조가 눈에 드러난다.

1. **조직을 첫 단계 행으로 그린다.** 이전에는 즐겨찾기 제목과 각 조직에 같은 굵기의 아이콘·제목을 쓰고 조직마다 8pt 간격과 선을 뒀다. 한 줄 높이와 굵기를 맞추고 선은 패널 경계에만 남긴다. 탐색기 제목 바로 아래에 조직을 표시한다.
2. **펼침 표시를 이름 앞에 둔다.** [펼침 표시](../apps/desktop/Sources/Workspace/Sidebar/SidebarTree.swift)는 깊이와 관계없이 오른쪽 끝에 있었다. 왼쪽 화살표부터 10pt씩 들여쓰고, 마우스가 들어오거나 키보드 포커스가 있을 때 가는 세로선으로 부모를 짚어 준다. 현재 공간에는 작은 색상 아이콘을, 열린 문서에는 한 줄 배경을 쓴다. 같은 문서가 즐겨찾기에도 있으면 아이콘으로만 표시한다. 작업 메뉴는 행에 마우스나 포커스가 올 때 보이고 우클릭과 VoiceOver로도 접근할 수 있게 한다.
3. **트리의 시작 위치를 고정한다.** [기존 위쪽 즐겨찾기](../apps/desktop/Sources/Workspace/Navigation/NavigationSidebar.swift)는 항목 수에 따라 남은 높이의 45%까지 늘어났다. 232pt 폭에서 1개가 4개가 되면 첫 조직이 78pt 내려갔다. 트리를 위에 두면 이 이동이 없다. 즐겨찾기를 더 자주 쓰면 이 목록을 위로 옮길 수 있다.

### 같은 면적에서 보이는 항목 수

232 × 600pt, 공유 버튼 없음, 즐겨찾기 4개가 모두 보이고 첫 15행에 조직 3개가 있는 경우다. 트리 행에는 조직·워크스페이스·폴더·문서를 모두 센다. 잘린 마지막 행은 제외했다.

| 배치 | 트리 행에 쓸 수 있는 높이 | 온전히 보이는 행 |
| --- | --- | ---: |
| 변경 전 | 600 − 제목 42 − 즐겨찾기 제목 26 − 항목 104 − 구분 여백 12 − 조직 여백 16 = 400pt | 15 |
| 두 패널로 정리하고 26pt 유지 | 600 − 제목 둘 52 − 항목 104 − 경계 1 = 443pt | 17 |
| 두 패널의 제목과 행을 24pt로 | 600 − 48 − 96 − 1 = 455pt | 18 |
| 두 패널의 제목과 행을 22pt로 | 600 − 44 − 88 − 1 = 467pt | 21 |

근거는 r6의 [간격](../apps/desktop/Sources/Workspace/Sidebar/SidebarLayout.swift)과 [패널 높이](../apps/desktop/Sources/Workspace/Navigation/Dock/SidebarColumn.swift), VS Code의 [파일 행 22 CSS px](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/workbench/contrib/files/browser/views/explorerViewer.ts#L75-L81)와 [기본 헤더·한글 굵기·도구 노출](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/base/browser/ui/splitview/paneview.css#L6-L108)이다. 현재 앱의 행은 22pt, 제목은 24pt, 경계는 7pt다. 위 숫자는 배치 계산이며, 그리기 성능은 아래에서 별도로 측정한다.

## 조작 규칙

| 입력 | 결과 |
| --- | --- |
| 하단 아이콘 클릭 | 한쪽 사이드바 전체를 선택한 패널로 전환한다. 위아래로 나눈 패널은 어느 아이콘을 눌러도 함께 열리거나 닫힌다. 반대편은 그대로 둔다. |
| 창 이동 | 왼쪽과 오른쪽 사이드바는 창 전체 높이를 차지한다. 위쪽 40pt의 빈 곳을 끌면 창이 움직인다. 탭 아래와 상태바 위 구분선은 문서 영역에만 그린다. |
| 사용자 아이콘 클릭 | 오른쪽 위의 아이콘으로 현재 계정과 설정을 연다. 오른쪽 패널을 접으면 탭 도구가 아이콘 왼쪽으로 이동하고 아이콘은 그대로 남는다. |
| 하단에서 아이콘 옮기기 | 사이드바를 접어도 아이콘은 창 하단의 같은 자리에 남고, 옅은 배경과 세로선으로 상태바와 구분한다. 같은 쪽에서는 아이콘 순서만 바뀐다. 반대쪽에 놓으면 해당 패널만 분리해 옮기며 열림 상태를 유지한다. |
| 하단 아이콘 또는 제목 끌기 | 아이콘과 이름이 포인터를 따라가며 놓을 수 있는 구역과 하단 아이콘 삽입 위치가 표시된다. 포인터가 들어간 구역은 더 진하게 표시한다. 창 좌우 끝의 36pt 너비 ‘전체’ 영역에 놓으면 전체 높이로 열고, 열린 패널의 위·아래 절반에 놓으면 그 방향으로 나눈다. 본문에 놓거나 Esc를 누르면 취소한다. 우클릭 또는 ⌥↓로도 위치를 바꾼다. |
| 경계 끌기 | 위아래 칸의 높이를 바꾼다. 더블클릭은 균등 분할, 방향키는 12pt 단위 조절이다. |
| 행 클릭 또는 Return | 조직·공간·폴더는 접기와 펼치기, 개요 문서는 열기다. 일반 파일은 기존처럼 더블클릭이나 Return으로 연다. macOS용 VS Code의 [Return 이름 변경](https://github.com/microsoft/vscode/blob/1.149.0/src/vs/workbench/contrib/files/browser/fileActions.contribution.ts#L54-L64)은 가져오지 않는다. |
| 트리에서 ↑↓, ←→ | 보이는 행 사이로 포커스만 옮긴다. ←는 접기 또는 부모, →는 펼치기 또는 첫 자식이다. 안내 행은 건너뛴다. |
| 문서에서 Space | 문서를 열고 트리에 포커스를 둔다. |
| 즐겨찾기 또는 ⌘K로 열기 | 현재 트리의 스크롤과 접힘을 보존한다. ‘탐색기에서 보기’를 실행하면 트리 패널과 원본의 상위 경로를 펼친다. |
| 항목 끌기 | 즐겨찾기는 목록 순서 변경, 트리 안은 권한 있는 현재 공간의 폴더 이동, 편집기는 문서 배치다. 패널 순서 변경과 드롭 대상을 공유하지 않는다. |

**즐겨찾기**는 [현재 공간별 문서·가지 목록](../apps/desktop/Sources/Workspace/Navigation/WorkspaceNavigation.swift)이다. 탭 아래 별표로 현재 항목을 추가한다. 항목을 오른쪽 클릭해 **삭제**를 선택하거나 포인터를 올려 오른쪽 **−**를 누르면 즐겨찾기에서만 빠진다. [추가한 항목](../apps/desktop/Sources/Workspace/Navigation/WorkspaceWindowNavigation.swift)은 패널이 열려 있을 때만 스크롤해 보여 준다. 목록이 비면 ‘즐겨찾기가 없습니다’로 표시한다.

**공유받은 항목**은 대상이 있을 때만 탐색기 제목 옆에 [기존 메뉴](../apps/desktop/Sources/Workspace/Collaboration/SharedWithMe.swift)를 둔다. 직접 공유받은 문서에서 같은 조직의 다른 자료까지 보이는 일은 없어야 한다. 조직 멤버와 권한 관리는 기존 관리 화면에서 계속 다룬다.

**위치**는 [사이드바 배치](../apps/desktop/Sources/Workspace/Navigation/Dock/SidebarLayoutModel.swift)에서 관리한다. 처음에는 오른쪽에 탐색기가 열린다. 하단의 별 아이콘을 누르면 즐겨찾기가 탐색기 자리에 열린다. 두 패널을 함께 보려면 한쪽 아이콘을 다른 패널의 위나 아래에 끌어 놓는다. 패널을 옮겨도 문서 탭과 본문 분할은 유지한다.

## 시안으로 확인한 범위

가상 문서로 만든 시안에서 경계를 91px 위로 올리자 즐겨찾기 영역이 110px에서 201px로 늘었다. 즐겨찾기를 위로 옮기고 양쪽을 접었다가 ‘탐색기에서 보기’를 실행하니 워크스페이스만 펼쳐졌다. 즐겨찾기를 다시 펼치자 조정한 크기가 복원됐다. 같은 문서를 두 곳에 고정 색으로 표시하면 선택이 두 개처럼 보여 트리 한 곳에만 배경을 남겼다.

시안의 별표와 위치 표시 버튼은 즐겨찾기 항목 수와 원본 경로를 바꿔 보기 위한 조작이다. 편집, 일반 파일, 멤버 관리, 서버 연결과 실제 저장은 시뮬레이션하지 않았다. 기존 구성도 배치를 대조하기 위한 축약본이다.

## 앱에서의 처리와 검증

- [즐겨찾기](../apps/desktop/Sources/Workspace/Navigation/FavoritesPanel.swift)와 탐색기는 위치를 바꿔도 각자 같은 스크롤 뷰를 계속 사용한다. 순서와 높이는 놓을 때 기록한다. 패널을 닫아도 내부 트리의 가지는 접지 않는다.
- [트리](../apps/desktop/Sources/Workspace/Sidebar/SidebarTree.swift)는 펼쳐진 가지의 깊이를 기록해 전체 행을 훑지 않고 필요한 열 너비를 계산한다. [데이터 소스](../apps/desktop/Sources/Workspace/Sidebar/WorkspaceSidebar.swift)는 AppKit이 요청한 행만 꺼낸다. 형제 배열 전체를 행마다 변환하던 비용을 없앴다.
- 다른 공간을 펼치면 기존 [목록 미리 읽기](../apps/desktop/Sources/Workspace/Library/WorkspacePreviews.swift)가 시작된다. 공간을 접으면 요청을 취소한다. 패널 높이·순서 변경으로 이 요청이 발생하지 않는지 [조작 검사](../apps/desktop/Tests/Workspace/WorkspaceExplorerLayoutChecks.swift)에서 확인한다.
- [좁은 창 검사](../apps/desktop/Tests/Workspace/WorkspaceSidebarChecks.swift)는 180pt 폭에서 16단계로 들어간 이름과 가로 스크롤을 확인한다. [키보드 검사](../apps/desktop/Tests/Workspace/WorkspaceSidebarKeyboardChecks.swift)는 방향키 이동과 현재 문서 표시, Space로 열고 포커스를 유지하는 동작을 확인한다.

## 성능 측정

전체 검사 후 `./script/ui-native checks --explorer-benchmark --draw`를 실행하면 같은 빌드로 로컬 Mac에서 탐색기 성능을 측정한다. [측정 코드](../apps/desktop/Tests/Workspace/ExplorerPerformance.swift)는 워크스페이스 창에 폴더 2,000개와 첫 폴더 안의 문서 8개를 표시한다. 동작마다 준비 8회를 제외하고 100회 측정한다. 시간은 AppKit 입력 처리부터 레이아웃과 Core Animation 그리기 제출까지다. 모니터에 표시될 때까지의 시간과 네트워크 대기는 포함하지 않는다.

아래는 즐겨찾기 분리와 임시 탭·한글 글꼴 변경 이전의 기록이다. 이 Mac에서 최적화 빌드와 232 × 600pt 창으로 측정했다. 접기와 펼치기는 50회씩 번갈아 실행했다. p95는 100번 중 95번째로 빠른 기록이다. 두 모드는 별도로 실행했다.

| 입력 한 번 | 배치까지 p95 | 그리기 제출까지 중앙값 | 그리기 제출까지 p95 |
| --- | ---: | ---: | ---: |
| 방향키로 위아래 이동 | 0.16ms | 1.49ms | 10.72ms |
| 문서 8개가 든 폴더 접기·펼치기 | 1.30ms | 1.99ms | 2.95ms |
| 폴더 2,000개가 든 상위 폴더 접기·펼치기 | 3.38ms | 1.89ms | 6.65ms |
| 경계를 1pt씩 드래그 | 0.24ms | 0.52ms | 8.69ms |
| 제목을 놓아 순서 변경 | 0.37ms | 0.71ms | 0.81ms |

순서 변경은 제목을 놓는 시점의 처리만 측정했다. 위 동작 중 워크스페이스 미리보기와 문서 열기 콜백 호출은 0회였다. 실제 응답 시간은 기기와 화면 상태에 따라 달라진다.
