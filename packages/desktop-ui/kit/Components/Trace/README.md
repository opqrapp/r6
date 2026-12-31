# Trace

작업 단계의 진행 상태와 세부 결과를 확인합니다.

```blood
deskui.trace(mut v, "steps", entries, opened,
    theme, |key| .Trace { key })
```

trace_toggle로 한 번에 한 단계의 상세 내용을 펼칩니다. 같은 버튼을 다시 누르면 접힙니다. 아직 상세 내용이 없는 단계에는 펼치기 버튼을 그리지 않습니다.

- `entries` (`[TraceEntry]`) 상태, 제목과 상세 내용입니다.
- `opened` (`Option<u64>`) 펼친 단계의 고유 키입니다.
