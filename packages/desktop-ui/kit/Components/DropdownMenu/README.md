# DropdownMenu

버튼에서 명령 목록을 열어 한 가지 동작을 선택합니다.

```blood
deskui.dropdown_menu(mut v, "sort", "정렬", items,
    menu, theme, send)
```

앱의 `SelectState.apply`에 `send`가 보낸 이벤트를 전달합니다. 위아래 방향키로 비활성 항목을 건너뛰고 Return으로 확정합니다. Esc 또는 바깥 클릭으로 취소합니다. 작업을 실행한 뒤 `selected`를 비워 다음 호출을 준비합니다.
