# Tabs

탭을 선택해 같은 자리에서 내용을 전환합니다.

```blood
deskui.tabs(mut v, "tabs", items, selected,
    theme, |key| .Tab { key })
```

탭을 클릭하거나 좌우 방향키로 전환합니다. 표시 항목이 변경되면 tab_key의 결과로 본문을 그립니다. 활성 탭이 없으면 None이 됩니다.

- `items` (`[SelectItem]`) 비활성 항목은 탐색에서 건너뜁니다.
- `current` (`u64`) 선택한 탭의 고유 키입니다.
