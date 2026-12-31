# ContextMenu

대상을 우클릭해 해당 항목에 적용할 작업을 선택합니다.

```blood
deskui.context_menu(mut v, "status", "상태", items,
    menu, theme, send)
```

`SelectState.apply`에 이벤트를 전달합니다. 우클릭, Control 클릭 또는 대상에 포커스를 둔 상태에서 Return으로 엽니다. 방향키로 이동하고 Esc로 닫습니다. `.Choose`에서만 선택한 키의 작업을 실행합니다.
