# Tooltip

버튼에 포인터를 올리거나 Tab으로 이동하면 설명을 보여 줍니다.

```blood
deskui.tooltip(mut v, "pin", "고정", hint, hover,
    theme, send, .Pin)
```

`HoverState.apply`로 포인터와 포커스 이벤트를 처리합니다. 비어 있는 설명은 표시하지 않습니다. Esc로 설명을 닫습니다. 설명에 조작이 필요하면 Hover Card를 사용합니다.
