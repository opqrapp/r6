# Popover

버튼 아래에 간단한 설정과 작업을 담은 패널을 엽니다.

```blood
v.stack("window", ui.Box.fill()) { mut v =>
    deskui.popover(mut v, "view", "보기 옵션", open, theme, change, settings)
    deskui.popover_backdrop(mut v, "outside", open, .Close)
}
```

`change`가 보낸 값을 `open`에 저장합니다. `settings`에 작업을 넣고 부모 열로 패널 폭을 정합니다. 바깥을 클릭해 닫으려면 창 크기 스택의 마지막 자식으로 `popover_backdrop`을 넣습니다. 배경 클릭은 아래 컨트롤로 전달되지 않습니다.

`change(false)`와 `.Close`를 같은 경로로 연결하고, 닫을 때 `cmds.focus`에 버튼 ID를 전달합니다. 예제의 버튼 ID는 `ui.key("window").child("view").child("trigger")`입니다.
