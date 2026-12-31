# Marker

대화 사이에 날짜, 진행 상태나 시스템 안내를 표시합니다. Status는 라이브 상태를 알리고 Divider는 양옆에 구분선을 붙입니다. 같은 대화에서 각 표식에 고유한 키를 지정하세요.

```blood
deskui.marker(mut v, "date", "오늘", .Divider, theme)
```

- `kind` (`MarkerKind`) Status, Note, Bordered, Divider
- `text` (`str`) 내용을 짧은 한 줄로 작성합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/marker)
