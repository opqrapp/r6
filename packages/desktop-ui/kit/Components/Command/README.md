# Command

명령을 검색하고 방향키와 Return으로 실행합니다.

```blood
deskui.command(mut v, "actions", "명령", items,
    command, theme, run_command)
```

`command.apply(items, move event)`가 키를 반환할 때만 명령을 실행합니다. 필터에서 벗어난 명령과 비활성 명령은 실행되지 않습니다. Esc는 검색어를 지웁니다.
