# 데스크톱 제품 화면 작성하기

한 창에 여러 기능이 함께 열린다. 검색은 검색 조건과 티켓을, 휴지통은 선택한 항목과 복구 초안을, 문서 찾기는 일치 위치와 바꿀 내용을 관리한다. 새 기능은 해당 기능의 모델부터 정하고, 다른 화면에 필요한 정보는 작은 인수나 메시지로 전달한다. 화면의 수명은 현재 창과 탭을 따른다.

목록, 트리, 인라인 편집을 추가할 때는 [보조 UI 레이아웃 가이드](layout-guide.md)에 따라 테마의 UI 간격과 행의 역할을 함께 사용한다.

## 화면을 읽는 순서

1. [장면](../Scene/paint.blood)이 로그인과 작업 창을 구분한다. [창 선언](../Shell/window_view.blood)은 일반 작업 창, 파일, 갤러리, 프로파일러를 선택하고 앞에 놓일 화면과 입력을 받을 메뉴를 정한다. [편집기 선언](../Scene/editor_view.blood)은 본문과 필드의 포커스, 커서, 애니메이션, 검사기 표시를 정한다.
2. [사이드바](../Shell/sidebar.blood)와 [팝오버](overlays.blood)가 보이는 화면만 구성한다. 레이아웃에 저장된 숫자 식별자는 이 경계에서 화면 종류로 해석한다. 겹친 메뉴를 닫을 때는 뒤에 있는 입력창과 선택을 보존한다.
3. 각 기능의 View는 모델을 읽어서 표시할 항목과 메시지를 반환한다. [버튼](action_button.blood), [패널](panel_header.blood), [목록](panel_rows.blood)이 렌더링과 클릭·접근성 정보를 연결한다. 최종 제출은 [기존 Desk UI 경로](../Scene/desktop_view.blood)를 쓴다.
4. [창 이벤트](../Scene/window_update.blood)와 [입력기 처리](../Scene/command_input.blood)를 거쳐 해당 기능이 메시지를 처리한다. 저장소 연동이나 화면 전환처럼 다른 모델에 영향을 주는 동작은 효과 실행 함수에 둔다. 메시지가 연이어 필요한 경우 [dispatch_panel](../../../../packages/desktop-ui/kit/Behaviors/Panel/README.md)을 사용한다.

## 작은 화면

[워크스페이스 만들기](../Shell/workspace_popover.blood)의 제출 버튼이나 [제목 표시줄](../Shell/titlebar.blood)의 탐색 버튼처럼 표시 조건, 접근성 이름, 명령을 한 함수에서 정한다. 같은 명령에 단축키가 연결되면 포인터와 동일한 명령 처리 경로를 사용한다. 한 번의 상태 변경으로 끝나는 작업은 해당 모델을 직접 갱신해도 된다.

다음은 실제 [파일 창](../Scene/standalone.blood)에서 쓰는 선언이다. 위치는 공통 도구가 계산한다.

```blood
actions: [
    .{ width: 54.0, button: .{ title: "저장", command: .{ op: .Save }, kind: .Ghost } },
    .{ width: 118.0, button: .{ title: "다른 이름으로 저장", command: .{ op: .SaveAs }, kind: .Ghost } },
    .{ width: 95.0, button: .{ title: "내보내기", command: .{ op: .ExportOutline }, kind: .Ghost } }
]
```

입력과 도구 막대를 조합할 때는 [PanelHeader와 PanelInput](../../../../packages/desktop-ui/kit/Components/Panel/README.md)을 쓴다. 각 화면은 자신의 메시지 타입을 선택한다. 예를 들어 [문서 찾기](../Shell/document_find_frame.blood)는 DocumentFindCommand, [전체 검색](../Shell/search_view_header.blood)은 SearchIntent를 쓴다.

## 저장이나 비동기 응답이 있는 화면

[이름 편집](../Scene/name_update.blood)은 제출 시점의 위치와 권한을 확인하고 저장 결과를 같은 상태 전이 함수에 돌려준다.

```blood
deskui.dispatch_panel(mut app, EntryNameMsg.Submit,
    |mut host, move msg| entry_name_update(mut host.shell, msg, text),
    |mut host, move effect| match effect {
        .Finish(ok) => .Finish(ok)
        .Change { op, target, parent } => .Next(.Saved(catalog_change(mut host, op, target, parent, text)))
    })
```

실패하면 원래 행에 초안과 오류를 남긴다. 비동기 작업은 요청을 보낸 뒤 현재 호출을 끝낸다. 응답이 도착하면 소유한 창과 요청 식별자, 현재 대상과 권한을 다시 검사한다. [서비스 패널 응답](../Scene/panel_reply.blood)은 결과 행의 소유권을 넘겨 큰 목록을 복제하지 않는다.

## 기능별 시작점

| 기능 | 화면 | 메시지·상태·효과 |
| --- | --- | --- |
| 로그인과 계정 | [입장 화면](../Scene/entry_frame.blood), [계정 메뉴](../Shell/account_menu.blood) | [로그인](../Scene/login_update.blood), [계정](../Scene/account_actions.blood) |
| 탐색기·즐겨찾기 | [트리](../Shell/space_rows.blood), [즐겨찾기](../Shell/pin_list.blood) | [이름 편집](../Scene/name_update.blood), [순서 이동](../Scene/pin_update.blood) |
| 조직·워크스페이스 | [조직 트리](../Shell/organization_tree_frame.blood), [초대](../Shell/organization_wizard_frame.blood), [생성](../Shell/workspace_popover.blood) | [조직 명령](../Scene/organization_commands.blood), [마법사](../Scene/organization_wizard_update.blood), [워크스페이스](../Scene/workspace_admin.blood) |
| 인박스·댓글·공유·웹 게시 | [공통 목록](../Shell/sidebar.blood), [공간 공유](../Shell/space_share_popover.blood), [게시](../Shell/publication_form.blood) | [패널 응답](../Scene/panel_reply.blood), [공유](../Scene/space_share.blood), [게시](../Scene/publication_update.blood) |
| 탭·분할·편집 도구 | [탭](../Shell/pane_tabs.blood), [패널](../Shell/pane_frame.blood), [서식](../Editor/selection_tools.blood), [링크](../Editor/selection_link.blood) | [서식 동작](../Editor/selection_actions.blood), [첨부](../Editor/attachment_form.blood) |
| 전체 검색·문서 찾기 | [검색 헤더](../Shell/search_view_header.blood), [찾기와 바꾸기](../Shell/document_find_frame.blood) | [전체 검색](../Scene/search_update.blood), [문서 찾기](../Scene/document_find_update.blood) |
| 휴지통·단축키 | [휴지통](../Shell/trash_panel.blood), [단축키](../Shell/shortcut_list.blood) | [휴지통](../Scene/trash_update.blood), [그룹 탐색](../Scene/shortcut_navigation.blood) |
| 명령 팔레트·설정 | [명령 목록](command_list.blood), [설정](../Shell/settings.blood), [치환](../Shell/replacement_list.blood) | [선택](../Shell/palette.blood), [글꼴](../Scene/font_update.blood), [치환](../Shell/replacement_update.blood) |
| 업데이트와 확인 | [업데이트](update_settings_popover.blood), [확인](confirmation_popover.blood) | [서버 재검증](../Scene/update_settings_commands.blood) |

## 성능과 회귀 검사

- 긴 목록은 [고정 높이와 그룹 목록](../../../../packages/desktop-ui/kit/Behaviors/Panel/panel_list.blood) 또는 [가변 높이](../../../../packages/desktop-ui/kit/Behaviors/Panel/variable_rows.blood)로 표시 범위를 계산한다. 그룹 제목을 셀 때는 원본 일부 또는 전체를 읽을 수 있다. 화면 밖의 각 행에 렌더링 노드를 만들 필요는 없다.
- [창 조합](../Shell/window_view_tests.blood)과 [상태 전이](../Scene/window_update_tests.blood)처럼 순수 함수의 반환값과 실제 컨트롤 연결을 나누어 검사한다. 한글 조합, 비활성 버튼, 오류 복구, 오래된 응답과 다른 창의 영향을 확인한다.
- [데스크톱 측정 결과](../../../../docs/performance/declarative-desktop.md)에 실행 조건과 측정 범위를 기록했다.
