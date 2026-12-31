# ScrollArea

정해진 높이 안에서 긴 내용을 스크롤합니다.

```blood
deskui.scroll_area(mut v, "history", 132.0,
    theme, draw_history)
```

휠과 트랙패드 입력 및 화면 경계 처리는 ui.View.scroll이 담당합니다. 위치를 유지할 때는 같은 키를 쓰고 초기화할 때는 새 키를 지정합니다.

- `height` (`f32`) 스크롤 영역의 높이를 pt로 지정합니다.
- `content` (`콜백`) 세로로 이어질 내용을 그립니다.
