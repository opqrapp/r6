# Panel

[패널 선언](panel.blood)은 입력 필드, 도구 막대, 지울 수 있는 요약을 조합한다. 화면이 메시지 타입과 편집 상태를 소유한다. 텍스트 원본은 그릴 때 전달하므로 매번 복사할 필요가 없다.

```blood
enum Msg { Start, Clear, Choose }

let header = deskui.PanelHeader<Msg> {
    input: .{
        focus: .Start, label: "이름", active: editing, hint: "이름 입력"
        clear: .{ command: .Clear, label: "지우기", icon: "xmark.circle.fill", style: .Field }
    }
    toolbar: [.{ command: .Choose, label: "그룹 선택", style: .Text { title: "그룹", width: 50.0 } }]
}
```

- 입력만 필요하면 `PanelInput<Msg>`를 쓴다. `compact_below`는 입력 아이콘과 지우기 영역을 뺀 라벨 폭 기준이다. `status`와 `trailing`은 입력 안의 오른쪽에 놓인다.
- `PanelInput.enabled`의 기본값은 true다. false이면 입력 포커스와 지우기, 입력 안의 모든 버튼을 비활성화한다. `active`가 true여도 비활성 필드는 입력기를 받지 않는다.
- `.Icon { size, inset }`은 아이콘 크기와 버튼 배경의 안쪽 여백을 지정한다. 클릭과 접근성 영역은 전체 칸을 유지한다.
- `caption`과 `toolbar`는 입력 아래 한 줄에 놓인다. `panel_toolbar_width`는 각 아이콘 칸과 텍스트 버튼의 지정 폭을 합한다. 비활성 버튼도 자리를 유지한다.
- 버튼의 `label`에는 접근성 이름을 쓴다. [닷빔 렌더러](../../../../../apps/desktop/BloodUI/Components/panel_header.blood)는 같은 영역과 명령으로 클릭과 키보드 탐색, 접근성을 연결한다. 비활성 버튼은 선택 상태를 알리면서 클릭과 키보드 탐색에서 제외한다.

화면마다 다른 메시지를 쓰려면 [상태 전이와 목록](../../Behaviors/Panel/README.md)을 참고한다. [갤러리의 Sidebar](../../../gallery/Data/preview.blood)는 기존 SidebarAction을 PanelButton의 메시지로 사용한다.

[선언과 폭 검사](panel_tests.blood)와 [렌더링 검사](../../../../../apps/desktop/BloodUI/Components/panel_header_tests.blood)를 참고한다.
