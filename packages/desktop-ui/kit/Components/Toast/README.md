# Toast

작업 결과와 실행 취소 버튼을 잠시 표시합니다.

```blood
deskui.toast(mut v, "save", notice, theme, send)
```

창 스택 안에 표시할 동안만 호출합니다. `action`이 비어 있으면 닫기만 표시합니다. `.Act`와 `.Dismiss`를 구분해 처리합니다. 자동 만료 시간은 앱이 `cmds.after`로 예약하고 현재 알림의 고유 키를 확인합니다.
