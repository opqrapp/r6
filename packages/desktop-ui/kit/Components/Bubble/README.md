# Bubble

대화 내용을 말풍선에 담고 반응이나 추가 동작을 붙입니다. joined로 연속된 대화를 표시합니다. 더 보기나 반응 버튼은 말풍선 내부의 클로저에 두고 상태는 앱에서 관리합니다.

```blood
deskui.bubble(mut v, "reply", "좋아요.", .{
    side: .Outgoing, tone: .Accent
}, theme) { mut _v => }
```

- `side` (`MessageSide`) 보낸 글은 끝, 받은 글은 시작에 정렬합니다.
- `tone` (`BubbleTone`) Default, Outline, Accent를 지원합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/bubble)
