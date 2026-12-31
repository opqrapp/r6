# Checkbox

전체와 일부 선택을 구분하고 클릭이나 Space로 전환합니다.

```blood
deskui.checkbox(mut v, "all", "전체 선택", state,
    false, theme, .Check)
```

`deskui.checked_next(state)`는 일부 선택과 해제를 선택으로, 선택을 해제로 바꿉니다. 이름과 표시가 하나의 클릭 영역입니다. Blood의 Switch 역할과 mixed 값으로 상태를 전달합니다.
