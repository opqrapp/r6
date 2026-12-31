# Badge

```blood
deskui.badge(mut v, "status", "완료", .Ok, theme)
deskui.count_badge(mut v, "inbox", "읽지 않음", unread, theme)
```

상태 배지는 `ui.kit.BadgeTone`과 함께 의미가 드러나는 글자를 쓴다. `.Link`도 클릭 동작은 없다.
수량 배지는 0일 때 공간을 차지하지 않는다. 100부터는 화면에 `99+`로 줄여 쓰고 접근성 이름에는 설명과 실제 수를 담는다.
