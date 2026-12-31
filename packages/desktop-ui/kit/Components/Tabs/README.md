# Tabs

탭을 선택해 같은 자리에서 내용을 전환합니다.

```blood
deskui.tabs(mut v, "tabs", items, selected,
    theme, |key| .Tab { key })
```

탭을 클릭하거나 좌우 방향키로 전환합니다. 표시 항목이 변경되면 tab_key의 결과로 본문을 그립니다. 활성 탭이 없으면 None이 됩니다.

- `items` (`[SelectItem]`) 비활성 항목은 탐색에서 건너뜁니다.
- `current` (`u64`) 선택한 탭의 고유 키입니다.

macOS 스타일은 글자와 클릭 영역을 고정하고 선택 표시만 이동합니다. 직접 구성하는 세그먼트에서는 같은 스택 안에 `deskui.segment_indicator(mut v, "indicator", count, selected, gap, theme)`를 먼저 그리고 그 위에 같은 너비의 버튼을 배치합니다. `count`는 버튼 수, `selected`는 0부터 시작하는 위치, `gap`은 버튼 사이 간격입니다. [갤러리 도구 막대](../../../gallery/Appearance/toolbar.blood)에서 사용 예를 볼 수 있습니다.
