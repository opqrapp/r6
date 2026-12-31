# Switch

```blood
deskui.switch(mut v, "alerts", "알림 받기", model.alerts, theme, Msg.ToggleAlerts)
```

레이블과 트랙은 하나의 동작을 공유한다. 메시지를 받은 모델이 값을 갱신하며 다음 렌더링에서 손잡이 위치와 접근성 상태에 반영된다.
포커스 대상은 스위치의 `action` 자식이다. 켜짐 여부가 바뀌어도 같은 키를 유지한다.
