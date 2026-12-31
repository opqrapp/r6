# Toggle

버튼을 누를 때마다 선택과 해제를 전환합니다.

```blood
deskui.toggle(mut v, "pin", "고정",
    .{ pressed: pinned }, theme, .Pin)
```

Tab으로 이동한 뒤 Space 또는 Return을 누르면 메시지가 전송됩니다. 호출자가 `pinned = !pinned`를 적용합니다.
