# Textarea

Return으로 줄을 나누고 줄 맨 앞에서 Backspace로 이전 줄과 합칩니다. 방향키로 이동하거나 마우스로 선택한 뒤 여러 줄을 붙여넣을 수 있습니다. 전체 값은 `notes.value()`로 읽습니다. 선택과 실행 취소는 줄 단위이며 자동 줄바꿈은 지원하지 않습니다.

```blood
deskui.textarea(mut v, "notes", "메모", notes,
    theme, |move event| .Notes { event: move event })
```

창에서 `host = window.host_handle()`을 얻고 `window.run_with`의 메시지 콜백에서 아래처럼 처리합니다. `prepare_selection`은 포인터로 선택한 줄만 측정하며 `ui.WindowHost`가 필요합니다. 창 없는 검사에서는 호스트 번호 0으로 측정하고 클립보드 원문을 직접 공급할 수 있습니다.

```blood
.Notes { event } => {
    notes.prepare_selection(event, host)
    let raw: Option<str> = if event.action is .Paste {
        ui.engine.host_clipboard_read(host)
    } else { .None }
    if notes.apply(move event, move raw) is .Some(id) {
        cmds.focus(id)
    }
}
```

Blood의 한 줄 입력기가 개행을 공백으로 바꾸므로, 변환된 붙여넣기 값에 공백이 있을 때만 `.Paste`로 원문을 요청합니다. 앱이 읽은 원문을 한 줄로 변환한 값이 입력기가 보낸 값과 다르거나 원문 읽기에 실패하면 본문과 선택을 유지합니다. CRLF, CR, LF를 한 줄바꿈으로 처리합니다.

줄마다 별도 입력 상태가 필요해 원문 복원은 한 번에 1MiB, 여러 줄 입력은 한 번에 1,024줄까지 허용합니다. 한도를 넘으면 일부만 삽입하지 않고 전체 입력을 거부합니다.
