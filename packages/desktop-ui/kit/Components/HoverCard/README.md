# HoverCard

이름에 포인터를 올리면 관련 정보와 작업이 나타납니다.

```blood
deskui.hover_card(mut v, "author", "@yuri", hover,
    theme, send, .Follow, profile)
```

`send`가 보낸 이벤트를 `HoverState.apply`로 전달합니다. 포인터가 머물거나 버튼에 포커스가 있으면 카드가 열립니다. `activate`는 이름을 직접 누를 때 실행할 동작입니다. Esc로 닫은 뒤에는 영역을 벗어나고 포커스도 떠나야 다시 열립니다.
