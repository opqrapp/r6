# Accordion

한 번에 한 항목을 펼치고 같은 제목을 다시 누르면 접습니다.

```blood
deskui.accordion(mut v, "faq", sections, active, theme,
    |key| .Pick { key }, answer)
```

제목마다 고유 키를 주고 `choose`가 보낸 값을 `active`에 저장합니다. `body`는 현재 열린 키의 내용만 그립니다. Tab으로 제목에 이동한 뒤 Return이나 Space로 전환합니다.
