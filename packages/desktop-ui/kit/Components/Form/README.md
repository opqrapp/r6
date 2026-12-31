# Form

제출할 때 필수 입력을 확인하고 오류를 입력한 자리에 표시합니다.

```blood
deskui.form(mut v, "form", "제출", status, theme,
    .Submit, |mut v| draw_fields(mut v))
```

제출할 때 `status.submit(valid)`가 참일 때만 저장합니다. 수정하면 `.Editing`으로 바꾸고 오류는 `deskui.field`에 전달합니다. 한 줄 입력의 Return도 같은 제출 메시지에 연결합니다.
