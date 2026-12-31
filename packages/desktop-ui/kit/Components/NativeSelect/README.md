# NativeSelect

목록이 닫혀 있을 때 방향키로 선택을 바로 바꿉니다.

```blood
deskui.native_select(mut v, "zone", "지역", items,
    zone, theme, change_zone)
```

메시지를 `deskui.native_select_apply(mut zone, items, action)`에 보냅니다. Blood 기본 목록 위에 닫힌 상태의 즉시 선택을 구현합니다. 열면 Return으로 확정하고 Esc로 취소합니다. OS 팝업 메뉴는 사용하지 않습니다.
