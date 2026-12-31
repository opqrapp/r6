# Drawer

아래에서 열린 패널의 손잡이를 아래로 끌면 닫힙니다.

```blood
deskui.drawer(mut v, "goal", open, "독서 목표",
    theme, || .Close, goal)
```

창 전체 스택의 마지막 자식으로 선언합니다. 손잡이를 아래로 36pt 이상 끌어 놓거나 배경, 닫기 버튼, Esc로 닫습니다. 드래그를 취소하거나 위로 끌면 유지합니다.
