# Select

```blood
deskui.select(mut v, "interval", "알림 시점", INTERVALS, s.interval, theme,
    |action| .Choose { action })
```

호출자는 `deskui.SelectState`를 보관하고 `.Choose { action }`을 받으면 `s.interval.apply(INTERVALS, action)`을 호출한다. 각 `deskui.SelectItem`의 `key`는 정렬해도 바뀌지 않는 고유한 `u64` 값이다. 항목을 교체할 때는 `s.interval.reconcile(INTERVALS)`로 사라진 키를 정리한다.

위아래 화살표는 비활성 항목을 건너뛰며 `focused`만 이동한다. Return, Space 또는 같은 항목에서 누르고 놓으면 `selected`가 바뀐다. Esc, 바깥 클릭, 다른 곳에 놓기는 선택을 취소한다. 펼친 상태에서 Tab을 누르면 닫히고 다음 Tab에 다음 컨트롤로 이동한다. 선택 가능한 항목이 없으면 펼칠 수 없다.
