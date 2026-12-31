# Breadcrumb

현재 위치를 확인하고 상위 경로로 이동합니다.

```blood
deskui.breadcrumb(mut v, "path", path,
    theme, |key| .Depth { key })
```

마지막 항목은 현재 위치이므로 동작하지 않습니다. 나머지 경로는 클릭 또는 키보드로 선택할 수 있습니다. 부모 경로로 이동하면 표시 범위를 갱신합니다.

- `path` (`[SelectItem]`) 최상위부터 현재 위치까지 나열합니다.
- `send` (`u64 → Msg`) 선택한 상위 항목의 키를 보냅니다.
