# Calendar

달을 이동하고 그레고리력의 날짜를 고릅니다.

```blood
deskui.calendar(mut v, "days", state, theme,
    |event| .Calendar { event })
```

CalendarState.apply에 이벤트를 전달합니다. 1년 1월에서 9999년 12월까지 표시합니다. 월 이동은 이전·다음 버튼으로, 날짜 선택은 Tab과 Space로 할 수 있습니다.

- `cursor` (`CalendarDate`) 표시할 달에 속하는 유효한 날짜입니다.
- `selected` (`Option<CalendarDate>`) 선택한 날짜를 달 이동 중에도 유지합니다.
