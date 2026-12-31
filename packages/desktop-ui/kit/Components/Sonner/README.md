# Sonner

여러 알림을 쌓아 두고 각 알림을 따로 닫습니다.

```blood
deskui.sonner(mut v, "stack", notices, theme,
    |id| .Dismiss { id })
```

`ui.kit.ToastQueue.with_max`로 표시 개수를 정하고 `push`에서 돌려준 키로 만료를 예약합니다. 알림별 `dismiss(id)` 또는 주기적인 `tick`을 사용합니다. 갤러리는 3개까지 쌓고 각각 4초 뒤에 닫습니다.
