# NavigationMenu

분류에 포인터를 올리고 링크를 선택해 문서를 이동합니다.

```blood
deskui.navigation_menu(mut v, "nav", groups, group,
    links, menu, theme, send)
```

`.Open`에 맞춰 `group`과 `links`를 바꾸고 새 `SelectState`를 `.Toggle`로 엽니다. `.Command`는 `apply`로 처리하고 `.Choose`에서 대상 문서를 엽니다. 마우스가 영역을 벗어나거나 Esc를 누르면 닫힙니다.
