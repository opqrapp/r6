# Progress

작업이 얼마나 진행됐는지 막대로 표시합니다. 범위를 넘은 값은 0과 1 사이로 제한합니다. 진행량을 알 수 없을 때는 Spinner를 사용하세요.

```blood
deskui.progress(mut v, "bar", "전송", 0.4, 300.0, theme)
```

- `fraction` (`f32`) 0부터 1까지의 진행률입니다.
- `width` (`f32`) 막대 전체 너비를 지정합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/progress)
