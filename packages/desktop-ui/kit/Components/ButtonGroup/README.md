# ButtonGroup

서로 관련된 동작을 한 줄이나 한 열에 모읍니다.

```blood
deskui.button_group(mut v, "periods", items,
    .Horizontal, theme, |key| .Period { key })
```

각 버튼은 Tab으로 이동하고 Space나 Return으로 실행합니다. `disabled` 항목은 메시지를 전송하지 않습니다.
