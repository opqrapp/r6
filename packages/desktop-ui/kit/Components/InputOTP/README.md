# InputOTP

한 입력칸에서 자리 수를 제한하고 숫자만 받습니다.

```blood
deskui.input_otp(mut v, "otp", "코드", code,
    .Six, theme, edit)
```

빈 전용 필드로 시작하고 편집마다 `deskui.otp_apply(mut code, .Six, change)`를 호출합니다. 숫자가 아닌 문자와 길이 초과 입력은 선택 영역을 보존하며 거부합니다. 자리 수가 바뀌면 필드를 초기화하세요.

숫자는 32pt 칸마다 따로 그립니다. 한 입력칸의 커서와 선택 범위도 같은 간격으로 계산합니다. Tab으로 한 번에 진입하고 방향키와 Shift로 자릿수를 선택할 수 있습니다.
