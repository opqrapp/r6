# Confirmation Popover

사용자가 고른 대상과 작업의 영향을 버튼 옆에서 확인합니다. 제목은 질문으로 쓰고 두 선택지에는 실행 결과를 적습니다.

```blood
let prompt = deskui.AlertPrompt {
    title: "초대를 취소할까요?", description: "이 초대로는 더 이상 참여할 수 없습니다."
    cancel: "아니요, 유지", confirm: "예, 초대 취소", destructive: true
}
deskui.confirmation_popover(mut v, "panel", open, prompt, "여백 · 멤버",
    "jun@example.com", theme, decide)
```

[갤러리의 Confirm Popover](../../../gallery/Overlays/examples.blood)처럼 버튼에 이어 같은 열에 넣습니다. 창의 마지막 자식으로 `popover_backdrop`을 추가하고 바깥 클릭은 취소와 연결합니다. 열면 `panel/actions/cancel`에 포커스를 두고 닫으면 원래 버튼으로 되돌립니다. Esc와 유지 버튼은 `.Cancel`을 보냅니다. `.Confirm`을 받으면 대상과 권한을 다시 확인하고 한 번만 실행합니다. 처리 중에는 다시 열지 않습니다.

글자를 직접 측정하는 호스트에서는 `confirmation_width(window.w) - 2.0 * SPACE_LG`를 본문 너비로 사용합니다. 문맥, 대상과 영향을 줄바꿈한 뒤 전체 줄 수를 `confirmation_layout(window, anchor, avoid, count)`에 넘깁니다. `anchor`는 원래 버튼, `avoid`는 직전 메뉴 항목입니다. 높이 300pt 이상, 너비 264pt 이상인 창에서 제목과 버튼을 고정하고 `confirmation_visible`이 반환하는 줄 수만큼 본문을 스크롤합니다. 버튼 이름과 스타일은 `AlertPrompt.button_label`과 `button_kind`로 얻습니다. Tab과 ⇧Tab은 `confirmation_next`로 두 선택지를 오갑니다.
