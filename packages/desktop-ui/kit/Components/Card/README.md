# Card

관련 있는 정보와 동작을 같은 영역에 묶습니다. 부모가 카드 폭을 지정합니다. 헤더 뒤에 구분선, 입력칸, 저장 버튼 등을 넣을 수 있습니다.

```blood
deskui.card(mut v, "book", theme) { mut v =>
    deskui.card_header(mut v, "head", "산책", "사진 8장", theme)
}
```

- `body` (`View → ()`) 헤더, 본문, 푸터를 자유롭게 조합합니다.
- `subtitle` (`str`) 헤더의 부연 설명을 비우면 제목만 보입니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/card)
