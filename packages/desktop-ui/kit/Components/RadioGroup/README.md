# RadioGroup

목록에서 하나만 고르고 방향키로 선택을 변경합니다.

```blood
deskui.radio_group(mut v, "time", items, selected,
    theme, |choice| .Radio { choice })
```

`selected = .Some(choice.key)`로 값과 `cmds.focus(choice.target)`으로 포커스를 함께 갱신합니다. 방향키는 비활성 항목을 건너뛰고 양 끝을 순환합니다.
