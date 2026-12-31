# DatePicker

선택기를 열고 날짜를 확정하거나 Esc로 닫습니다.

```blood
deskui.date_picker(mut v, "date", "날짜 선택",
    state, theme, |event| .Picker { event })
```

DatePickerState.apply로 월 이동과 날짜 확정을 구분합니다. 버튼을 다시 누르거나 Esc를 누르면 선택값을 유지합니다. 바깥 클릭으로 닫으려면 창 스택 맨 끝에 열린 동안 `deskui.popover_backdrop`을 배치하고 `.Calendar { action: .Cancel }`을 전달하세요. 닫은 뒤 `cmds.focus`로 원래 버튼에 포커스를 돌려줍니다.

- `placeholder` (`str`) 선택 전 버튼에 표시할 문구입니다.
- `open` (`bool`) 날짜를 고르면 달력을 닫습니다.
