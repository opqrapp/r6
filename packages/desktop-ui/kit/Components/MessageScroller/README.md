# MessageScroller

새 메시지를 따라가거나 대화의 읽던 위치를 유지합니다.

```blood
deskui.message_scroller(mut v, "chat", lines,
    state, theme, |event| .Read { event })
```

TranscriptState.apply에 전체 대화와 이벤트를 전달합니다. 휠이나 이전·다음으로 메시지 단위로 이동합니다. Jump로 특정 키를 찾고 Latest로 자동 추적을 재개합니다. 높이는 표시된 메시지 길이에 따라 달라집니다.

- `anchor` (`Option<u64>`) 맨 위에 보이는 메시지의 키입니다.
- `visible` (`u64`) 화면에 표시하는 메시지 수입니다.
