# Item

목록 한 행에 미디어와 설명, 동작을 함께 배치합니다. 설명을 생략하면 제목만 표시합니다. 두 클로저에 선언하는 뷰의 키는 같은 행 안에서 중복되지 않아야 합니다.

```blood
deskui.item(mut v, "row", "뉴스레터", "격주 발행", theme,
    |mut _v| {}, |mut a| deskui.button(mut a, "join",
        "구독", .{}, theme, .Subscribe))
```

- `media` (`View → ()`) 왼쪽에 사진이나 아이콘을 그립니다.
- `actions` (`View → ()`) 오른쪽에 독립적인 조작을 배치합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/item)
