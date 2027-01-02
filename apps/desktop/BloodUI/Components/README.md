# Blood UI 컴포넌트 둘러보기

작업 창에서 **보기 → UI 컴포넌트 둘러보기**를 선택하거나 **⇧⌘P**를 누르고 `컴포넌트`를 검색해 Return을 누른다. 다시 실행하면 같은 창이 앞으로 온다. 데이터는 이 창 안에서만 유지된다. **초기화**로 예시를 되돌리거나 **⌘W**로 창을 닫는다.

작업 창과 둘러보기 창은 모두 **Figma UI3** 스타일을 쓴다. 둘러보기의 화면 모드와 야간 집필은 작업 창과 독립적으로 바꿀 수 있다. 세 가지 스타일을 비교하려면 [Desk UI 갤러리](../../../../packages/desktop-ui/README.md#갤러리-빌드)를 연다.

## 직접 확인하기

| 위치 | 해 볼 일 | 확인할 변화 |
| --- | --- | --- |
| 화면 모드 | 시스템, 라이트, 다크를 바꾸고 야간 집필을 켰다 끈다. | 배경, 선택, 강조, 키캡, 아이콘과 22개 색상 견본이 바뀐다. 작업 창의 모드가 유지된다. |
| 버튼과 스위치 | 확인을 누른 채 밖에서 놓고, 버튼 안에서 다시 클릭한다. 별표를 토글한다. | 버튼 안에서 놓은 경우에만 실행 횟수가 올라간다. 별표의 모양과 선택 상태가 바뀐다. |
| 입력 필드 | 검색에서 ‘노트’를 입력하고 지우기 버튼을 누른다. 텍스트로 전환해 받침과 이모지를 입력하고 ⌘Z를 누른다. | 검색 중에는 ‘작업 노트’만 남는다. 텍스트 모드에서는 목록을 유지한다. |
| 탭과 목록 | 목록에서 항목을 열고 탭을 닫거나 더한다. | 선택이 목록과 탭에 함께 반영된다. 예시 문서는 세 개다. |
| 도구 막대 | 조직과 인박스를 차례로 두 번씩 누른다. | 초대 점과 읽지 않은 대화 수가 사라졌다 다시 나타난다. |
| 색상 견본 | 색상 칸을 누르거나 방향키와 Space로 선택한다. | 색상의 용도가 표시된다. 실제 테마와 같은 함수를 거쳐 그려진다. |

확인 버튼을 누른 채 밖으로 끌었다가 놓으면 동작이 실행되지 않는다. **보조 버튼 활성화** 스위치를 바꾸면서 다른 창의 스위치가 움직이지 않는지 확인한다. 더 보기 메뉴를 열어 그림자가 잘리지 않는지 살핀다.

작업 창에서는 문서 탭을 바꿔 선택 배경이 즉시 전환되고 제목과 닫기 버튼의 위치는 유지되는지 확인한다. 편집기 글꼴의 서체 선택기를 길게 눌렀다가 놓아 본다. 탭을 오른쪽 클릭해 연 메뉴와 하위 메뉴에서 강조된 명령이 포인터 위치와 일치해야 한다. 명령 팔레트에서 한글을 조합한 뒤 전체를 선택해 글자가 배경 위에 보이는지 확인한다.

F6로 조작을 시작한다. Tab과 ⇧Tab은 그룹 사이를 이동한다. 방향키와 Home, End는 그룹 안에서 움직인다. Space 또는 Return으로 실행하고 Esc로 입력에 돌아간다. 보조 버튼 활성화를 끄면 키보드 탐색에서 해당 버튼을 건너뛴다. 조합 중인 키는 입력 소스가 먼저 처리한다.

## 패널을 선언할 때

[데스크톱 제품 화면 작성하기](screens.md)에서 화면별 상태, 메시지, 효과와 적용 예제를 확인할 수 있다.

1. 화면이 편집 상태와 메시지 타입을 소유한다. [전체 검색 헤더](../Shell/search_view_header.blood)처럼 상태와 폭에서 [PanelHeader](../../../../packages/desktop-ui/kit/Components/Panel/README.md)를 만든다. 버튼에는 메시지, 접근성 이름과 활성화 조건을 적는다.
2. [draw_panel_header](panel_header.blood)에 헤더, 현재 텍스트와 화면의 메시지를 [PanelCommand](panel_command.blood)로 바꾸는 함수를 넘긴다. 반환값은 목록이 시작되는 y 좌표다. [단축키 검색](../Shell/shortcut_list.blood)은 입력만 필요해서 `draw_panel_input`을 쓴다.
3. [panel_list_view](panel_list.blood)에 안내 문구와 행 유무, 대체 목록 유무, 빈 화면 문구를 넘긴다. [draw_panel_rows](panel_rows.blood)가 스크롤바와 가시 영역을 담당한다. [즐겨찾기](../Shell/pin_list.blood)는 일반 목록, [검색 결과](../Shell/find_rows.blood)는 그룹이 있는 목록의 예다.
4. 상태를 바꾼 뒤 외부 작업이 필요하면 [dispatch_panel](../../../../packages/desktop-ui/kit/Behaviors/Panel/README.md)에 갱신 함수와 효과 실행 함수를 전달한다. [검색 상태 전이](../Scene/search_update.blood)는 독립적으로 검사할 수 있다.

## 컴포넌트를 추가할 때

- [Desk UI](../../../../packages/desktop-ui/kit)에서 공통 위젯과 스타일을 정의한다. [화면 선언](../Scene/desktop_view.blood)은 실제로 표시할 컨트롤을 `ui.View`에 배치하고, [입력 선언](view_actions.blood)과 [클릭 판정](view_picking.blood)은 접근성에 사용하는 영역을 공유한다. 공통 컨트롤을 그린 직후 `part`로 명령을 연결한다. 누름 상태는 화면에 줄여 표시된 글자와 관계없이 해당 명령을 따라간다.
- [view_controls.blood](view_controls.blood)에서 버튼과 설정 선택 행을 구성한다. [frame_colors.blood](frame_colors.blood)에서 편집기와 패널이 쓸 역할별 색상을 계산한다.
- [controls.blood](controls.blood)에서 표면, 캡션, 심벌, 입력 필드, 세그먼트, 스위치와 키캡을 조합한다. [badge.blood](badge.blood)의 숫자 배지는 99+까지 표시하며 접근성 이름에는 실제 수를 남긴다.
- 긴 목록에는 [side_scrollbar](scrollbars.blood)에 본문 영역, 전체 행 수, 보이는 행 수, 첫 행 번호와 [스크롤 영역](../Scene/scrollbar_activity.blood)을 넘긴다. 휠을 처리할 때 같은 영역으로 `show_scrollbar`를 호출하면 그 영역의 표시 시간만 갱신된다. [Desk UI 스크롤바](../../../../packages/desktop-ui/kit/Components/Scrollbar/README.md)가 표시 위치와 길이, 누른 지점과 드래그 비율을 계산한다. 스크롤할 수 있는 동안 같은 위젯을 유지해 숨길 때도 애니메이션이 끝나게 한다.
- 일반 목록에서는 행 선택과 패널 크기 조절이 클릭을 받는다. 드래그를 지원하는 화면은 [본문](../Scene/page_scrollbar.blood)이나 [단축키 목록](../Scene/shortcut_navigation.blood)처럼 누른 대상을 유지하고 비율을 각각 문서 위치와 행 번호로 바꾼다.
- 대용량 문서와 로컬 링크 미리보기는 [텍스트 뷰 연결부](../Native/TextScrollHost.m)에서 표시 범위와 포인터 입력을 [Blood 장면](../Scene/native_scrollbar.blood)에 전달한다. 손잡이 위치와 애니메이션은 같은 Desk UI 컴포넌트가 계산하고 텍스트 선택과 휠 입력은 기존 텍스트 뷰에서 처리한다.
- [팝오버 위치](../Scene/popover_position.blood)는 각 창에서 마지막으로 표시한 화면을 기준으로 한다. 화면에 그린 위치로 포인터와 접근성 영역을 판정하고, 눌렀다 놓을 때는 애니메이션을 적용하기 전의 위치로 같은 컨트롤인지 확인한다.
- 화면별 의미와 상태는 호출자가 소유한다. [parts.blood](parts.blood)의 `part`에 그리기와 같은 사각형을 넘겨 클릭 영역과 접근성 요소를 함께 만든다. 이름은 아이콘 코드 대신 사용자가 하는 동작으로 쓴다. 비활성 요소도 상태를 노출한다.
- 같은 그룹의 명령과 두 인수는 각 항목을 구분해야 한다. [focus.blood](focus.blood)는 그룹별 마지막 위치를 기억한다. [press.blood](press.blood)는 누른 뒤 놓을 때 명령, 이름, 위치와 크기를 다시 확인한다. 끌어서 이동할 수 있는 본래 탭, 목록과 도구 막대는 각자의 드래그 처리를 사용한다.
- Figma UI3에서 키보드 포커스 링은 화면에 보이는 컨트롤의 윤곽을 따른다. 클릭과 VoiceOver에는 기존 행 전체를 쓸 수 있다. [Desk UI의 포커스 링](../../../../packages/desktop-ui/kit/Tokens/focus_ring.blood)은 일반 버튼과 상태바, 간격이 좁은 행에 맞춰 선의 위치를 정한다.
- [theme.blood](theme.blood)에 정의된 색상 역할을 사용한다. [macOS 연결](../Native/Appearance.m)이 시스템 강조색, 대비 증가와 투명도 감소를 전달한다. macOS 26 이상에서는 유리 재질을 지원하는 SDK로 빌드한 경우 시스템 유리 효과를 쓴다. 글꼴은 나눔스퀘어 네오를 기본으로 하고 코드와 사용자가 선택한 본문 글꼴을 구분한다.
- 새 동작을 [예시 화면](gallery_frame.blood)과 [예시 전용 처리기](gallery.blood)에 넣는다. 미리보기는 별도 Blood 편집 상태를 갖는다. 저장과 동기화에 연결되는 명령을 직접 호출하지 않는다.

예를 들어 선택 가능한 행은 아래처럼 구성한다. 사각형과 라벨은 포인터, 키보드와 VoiceOver가 공유한다.

```blood
selection_surface(mut f, rect, selected)
caption(mut f, inset_box(rect, 4.0), name, 13.0, INK, selected, false)
part(mut f, Hit { rect, op: .OpenDocument, a: value_arg(id) }, name, LIST_ITEM, selected, true)
```

## UI 살펴보기에서 요소 구분하기

[요소 판정](../Inspection/inspect_elements.blood)은 `caption`의 표시 칸, `symbol`의 실제 그림 영역, Desk UI 위젯과 배지를 읽는다. 배경과 장식은 건너뛴다. 기능 이름이 필요한 요소는 [UI 용어 사전](../../../../docs/ui-glossary.md)에 이름을 등록하고 그릴 때 `UITerm`을 전달한다. 예를 들어 즐겨찾기 출처는 아래와 같이 선언한다.

```blood
caption(mut f, rect, source, PANEL_META_SIZE, BROWSE_NOTE, false, false, .Some(.PinPath))
```

표시만 하는 요소에 클릭 영역이나 VoiceOver 항목을 추가하지 않는다. 검사 경로에는 용어와 화면상 순번만 사용한다. 문서 내용, 경로 문자열, 접근성 라벨은 넣지 않는다.

## 구현을 참고한 곳

[Switchblade의 공통 뷰](https://github.com/anomalyco/switchblade/blob/a9f37426766e98b65757f5db1a26a12ad61b1fca/src/views/view_components.blood), [테마](https://github.com/anomalyco/switchblade/blob/a9f37426766e98b65757f5db1a26a12ad61b1fca/src/ui/theme.blood), [macOS 호스트](https://github.com/anomalyco/switchblade/blob/a9f37426766e98b65757f5db1a26a12ad61b1fca/libs/ui/mac/shell_mac.m)를 참고해 Blood에서 화면과 상태를 만들고 AppKit에서 창과 시스템 재질을 연결한다. [Vercel UI의 도구 막대](https://github.com/vercel-labs/ui/blob/15e4f4b19f7c0f1efaa51ce092f0d967758267c9/packages/core/src/components/toolbar/toolbar.ts)와 [그룹별 포커스](https://github.com/vercel-labs/ui/blob/15e4f4b19f7c0f1efaa51ce092f0d967758267c9/packages/core/src/foundation/focus/roving-focus.ts)를 참고해 키보드 이동과 상태 표기를 Blood 이벤트로 구현했다.

## 검사

저장소 루트에서 [비UI 검사](../README.md#로컬-검사와-빌드) `fnox exec -- ./script/test.sh --no-ui`를 실행한다. [단위 검사](component_tests.blood)와 [통합 검사](../Tests/ControlDriver.m)는 실제 Blood 상태, 버튼 좌표, 화면 크기, 한글 조합, 키보드와 접근성 동작 요청, 창 간 상태 분리를 확인한다. 그리기 명령은 검사 대역으로 받는다. 실제 VoiceOver 낭독, 픽셀, 두벌식과 후보창은 별도로 확인해야 한다.
