# Separator

가로선이나 세로선으로 콘텐츠를 구분합니다. 가로선은 부모의 너비를 채웁니다. 세로선은 높이가 정해진 행에 넣으세요. 화면 읽기 순서에는 포함하지 않습니다.

```blood
deskui.separator(mut v, "line", .Horizontal, theme)
```

- `axis` (`SeparatorAxis`) Horizontal은 가로, Vertical은 세로입니다.
- `theme` (`Theme`) 테마에 맞는 경계선 색을 사용합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/separator)
