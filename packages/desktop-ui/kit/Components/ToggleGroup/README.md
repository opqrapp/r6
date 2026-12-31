# ToggleGroup

여러 버튼의 선택 상태를 함께 관리합니다.

```blood
deskui.toggle_group(mut v, "styles", items, styles,
    theme, |key| .Style { key })
```

`styles.apply(items, .Multiple, key)`로 복수 선택을 처리합니다. `.Single`로 지정하면 한 항목만 유지합니다. 선택된 항목을 다시 누르면 해제됩니다.
