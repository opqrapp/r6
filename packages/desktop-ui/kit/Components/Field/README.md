# Field

입력칸에 이름, 도움말과 검증 오류를 묶어 표시합니다.

```blood
deskui.field(mut v, "alias", info, theme,
    |mut v| draw_input(mut v))
```

같은 제목을 자식 입력칸의 접근성 이름으로 지정합니다. `info.error`를 비우면 `info.hint`가 다시 나타납니다.
