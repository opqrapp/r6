# Sheet

창 가장자리에서 작업 패널을 열어 설정을 조정합니다.

```blood
deskui.sheet(mut v, "view", open, "목록 설정",
    .Right, theme, || .Close, settings)
```

창 전체 스택의 마지막 자식으로 넣습니다. 좌우 패널은 창 높이를 채우고 위아래 패널은 내용 높이에 맞춥니다. `close`에서 `open`을 끄고 원래 위치로 포커스를 돌립니다.
