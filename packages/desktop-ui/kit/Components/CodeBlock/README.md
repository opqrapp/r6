# CodeBlock

코드를 줄 번호와 함께 표시하고 원문을 복사합니다.

```blood
deskui.code_block(mut v, "code", source,
    .{ title: "issue.blood", diff: true },
    theme, .Copy)
```

복사 버튼은 호출자가 지정한 메시지를 보냅니다. 갤러리는 네이티브 창의 클립보드에 줄 번호를 제외한 원문을 쓰고 성공 여부를 표시합니다.

- `numbered` (`bool`) 줄 번호 표시 여부를 정합니다.
- `diff` (`bool`) 추가한 줄과 삭제한 줄에 색을 입힙니다.
