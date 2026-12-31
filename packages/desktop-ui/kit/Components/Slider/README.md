# Slider

손잡이를 끌거나 키보드로 범위 안의 값을 조절합니다.

```blood
deskui.slider(mut v, "volume", "음량", volume,
    .{ max: 100.0, step: 5.0 }, theme, set_volume)
```

Blood 기본 슬라이더의 포인터 캡처와 키보드 조작을 사용합니다. 방향키는 한 단계, Page Up과 Page Down은 열 단계, Home과 End는 양 끝으로 이동합니다.
