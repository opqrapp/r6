# Direction

하위 요소의 읽기 방향과 정렬을 한 번에 전환합니다. Blood의 방향 상속을 사용합니다. 사용자가 직접 그리는 화살표나 이전·다음 키의 의미도 방향에 맞게 정하세요.

```blood
deskui.direction(mut v, "rtl", .RightToLeft) { mut v =>
    deskui.typography(mut v, "text", "مرحبا", .Body, theme)
}
```

- `flow` (`ui.Direction`) LeftToRight, RightToLeft, Inherit
- `body` (`View → ()`) 내부에서 v.rtl()로 유효한 방향을 확인합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/direction)
