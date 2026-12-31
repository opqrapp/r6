# AspectRatio

너비와 가로세로 비율로 콘텐츠 높이를 계산합니다. 자식은 프레임에서 잘립니다. 분모가 0이거나 크기가 유한한 양수가 아니면 프레임을 그리지 않습니다.

```blood
deskui.aspect_ratio(mut v, "photo", 240.0, 1.5) { mut v =>
    v.image("cover", .{ w: 240.0, h: 160.0 }, image)
}
```

- `width` (`f32`) 프레임 너비를 포인트 단위로 전달합니다.
- `ratio` (`f32`) 너비를 높이로 나눈 양수입니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/aspect-ratio)
