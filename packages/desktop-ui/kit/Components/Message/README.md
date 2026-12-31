# Message

보낸 사람, 본문과 전송 상태를 대화 단위로 묶습니다. 본문에 Bubble, Attachment 등 원하는 구성 요소를 넣으세요. MessageSide가 같은 말풍선과 묶으면 정렬이 일치합니다.

```blood
deskui.message(mut v, "post", .{ author: "시온" }, theme) {
    mut v => deskui.typography(mut v, "body", "안녕!",
        .Body, theme)
}
```

- `avatar` (`Option<AvatarSpec>`) 보낸 쪽에 따라 좌우에 표시합니다.
- `footer` (`str`) 시간이나 전송 결과를 본문 아래에 둡니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/message)
