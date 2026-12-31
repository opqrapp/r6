# Label

이름을 눌러 연결된 입력칸으로 이동합니다.

```blood
deskui.label(mut v, "label", "표시 이름", false,
    theme, .Focus { id })
```

대상 키를 `v.scope_id().child("name")`으로 계산하고 메시지에서 `cmds.focus(id)`를 호출합니다. 동작이 없는 표시용 이름은 `deskui.field_label`을 씁니다.
