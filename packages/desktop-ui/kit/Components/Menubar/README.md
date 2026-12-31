# Menubar

여러 명령 메뉴를 나란히 두고 좌우 방향키로 전환합니다.

```blood
deskui.menubar(mut v, "bar", groups, group, items,
    menu, theme, send)
```

`.Open`에서는 `group`을 새 키로 바꾸고 그 그룹의 `items`로 `SelectState`를 초기화한 뒤 `.Toggle`로 엽니다. `.Command`는 같은 항목 목록에 `apply`합니다. 좌우 키로 그룹을 옮기고 위아래 키로 명령을 선택합니다.
