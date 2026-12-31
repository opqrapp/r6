# Dialog

작업에 집중하도록 배경 입력을 막는 대화상자를 엽니다.

```blood
deskui.dialog(mut v, "dialog", open, "알림 설정",
    theme, || .Close, settings)
```

대화상자를 창 전체 크기인 `v.stack`의 마지막 자식으로 선언합니다. `body`에는 원하는 입력과 버튼을 넣습니다. 닫기, 배경 클릭, Esc에서 보내는 메시지를 받아 `open`을 끄고 원래 버튼으로 포커스를 돌립니다.
