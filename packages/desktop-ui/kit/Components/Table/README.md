# Table

열 제목과 행을 맞춰 읽기 전용 표로 표시합니다.

```blood
deskui.table(mut v, "issues", headers, rows, theme)
```

열 제목만큼 같은 너비의 셀을 표시합니다. 짧은 행은 빈 칸으로 채우며 넘치는 셀은 생략합니다. 표시할 행의 범위는 호출자가 결정합니다.

- `headers` (`[str]`) 표시할 열의 순서를 정합니다.
- `rows` (`[TableRow]`) 고유 키와 셀 문자열을 전달합니다.
