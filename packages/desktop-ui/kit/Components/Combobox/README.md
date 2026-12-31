# Combobox

검색어로 목록을 좁힌 뒤 한 항목을 선택합니다.

```blood
deskui.combobox(mut v, "city", "도시", items,
    city, theme, choose_city)
```

`city.apply(items, move event)`가 ID를 반환하면 `cmds.focus(id)`를 호출합니다. ↑↓와 Return은 탐색과 확정에 사용합니다. Esc는 선택을 유지하고 검색어만 지웁니다. 페이지를 나갈 때 `city.close()`를 호출합니다.
