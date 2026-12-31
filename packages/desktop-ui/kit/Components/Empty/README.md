# Empty

목록이 비어 있는 이유와 첫 동작을 안내합니다. 명령을 받은 앱이 실제 항목을 추가한 다음 목록으로 바꿉니다. 입력이 필요한 경우 인라인 편집기를 연결하세요.

```blood
deskui.empty(mut v, "notes", .{ title: "노트가 없습니다" },
    theme) { mut v =>
    deskui.button(mut v, "new", "만들기", .{}, theme, .New)
}
```

- `icon` (`str`) 비어 있으면 아이콘을 생략합니다.
- `actions` (`View → ()`) 빈 상태에서 실행할 작업을 배치합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/empty)
