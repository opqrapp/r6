# Sidebar

목록에서 항목을 선택하고 패널을 접거나 펼칩니다.

```blood
deskui.sidebar(mut v, "rail", "문서", items,
    state, theme, |event| .Sidebar { event })
```

높이를 정한 가로 행에 넣고 SidebarState.apply로 메시지를 처리합니다. 방향키는 비활성 항목을 건너뜁니다. 본문은 선택한 항목의 키로 그립니다.

- `items` (`[SelectItem]`) 이름과 고유 키, 비활성 상태입니다.
- `collapsed` (`bool`) 접어도 선택값을 유지합니다.
