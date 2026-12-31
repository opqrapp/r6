# Skeleton

불러올 내용의 크기에 맞춰 자리를 미리 잡습니다. 로딩 중에만 앱 타이머로 phase를 변경합니다. 동작 줄이기 모드에서는 고정값을 전달하세요. 원형은 짧은 변을 기준으로 합니다.

```blood
deskui.skeleton(mut v, "face", .{ w: 40.0, h: 40.0 },
    .Circle, phase, theme)
```

- `shape` (`SkeletonShape`) Line, Panel, Circle을 지원합니다.
- `phase` (`f32`) 한 주기 동안 0에서 1로 바꿉니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/skeleton)
