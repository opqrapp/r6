# Typography

제목과 본문, 인용문에 일관된 서식을 적용합니다. 제목 단계는 접근성 제목으로 표시합니다. 사용자 정의 뷰에서 `theme.font(.Body)`로 현재 스타일의 글꼴과 줄 높이를 얻습니다. `deskui.type_font(.Body)`는 기존 기본 규격을 유지합니다. 마크다운 변환은 호출자가 맡습니다.

```blood
deskui.typography(mut v, "headline", "한강을 따라",
    .H2, theme)
```

- `role` (`TypeRole`) H1–H4, Lead, Body, Small, Muted, Quote, Code
- `text` (`str`) 부모의 폭에 맞춰 본문을 표시합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/typography)
