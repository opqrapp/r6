# DataTable

문서를 검색하고 열을 정렬하거나 행을 선택합니다.

```blood
deskui.data_table(mut v, "grid", headers, rows,
    state, theme, |move event|
        .Grid { event: move event })
```

DataTableState.apply에 현재 행, 열 개수와 메시지를 전달합니다. 열 제목을 누를 때마다 텍스트 정렬 방향이 바뀝니다. 입력값은 대소문자를 구분하며 선택은 행의 고유 키로 유지됩니다.

- `query` (`ui.TextField`) 표시하는 열의 텍스트에서 검색합니다.
- `size` (`u64`) 한 페이지에 표시할 행 수입니다.
