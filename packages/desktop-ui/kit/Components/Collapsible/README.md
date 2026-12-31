# Collapsible

제목을 눌러 관련 내용을 한꺼번에 펼치거나 접습니다.

```blood
deskui.collapsible(mut v, "more", "파일", open,
    theme, .Toggle, files)
```

제목을 활성화할 때마다 `open`을 반전합니다. 접으면 `body`를 호출하지 않으므로 입력값은 앱의 상태에 둡니다.
