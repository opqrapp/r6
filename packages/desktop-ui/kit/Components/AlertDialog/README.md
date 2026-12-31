# AlertDialog

결과를 알려 주고 중요한 동작을 실행하기 전에 다시 묻습니다.

```blood
deskui.alert_dialog(mut v, "alert", open, prompt,
    theme, decide)
```

창 크기 스택의 마지막 자식으로 선언합니다. `AlertPrompt`의 `description`에 대상과 영향을 적습니다. 배경 클릭을 무시하고 Esc는 `.Cancel`을 보냅니다. 앱은 `.Confirm`에서만 작업을 수행하고 취소 버튼에 처음 포커스를 둡니다.
