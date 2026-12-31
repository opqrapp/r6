# Input

```blood
deskui.input(mut v, "name", "이름", model.name, theme, |move change| Msg.Edit { change: move change })
```

한 줄 입력의 `ui.TextField`를 모델에 보관한다. 변경 메시지를 받으면 `model.name.apply_change(change)`를 호출하고 반환값을 확인한다.
조합, 선택, 실행 취소 기록을 유지하려면 매 프레임 필드를 다시 만들지 않는다. `read_only`를 켜면 편집이 차단된다.
