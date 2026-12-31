# Carousel

이전·다음 버튼 또는 드래그로 카드를 넘깁니다.

```blood
deskui.carousel(mut v, "cards", index, count,
    theme, |index| .Slide { index }, slide)
```

본문을 좌우로 24pt 넘게 드래그하거나 키보드 방향키로 넘깁니다. 본문 콜백에는 뷰와 현재 인덱스를 전달합니다. 빈 배열에서는 카드를 그리지 않습니다.

- `index` (`u64`) 첫 카드는 0이며 양 끝에서 멈춥니다.
- `slide` (`콜백`) 현재 카드의 본문을 그립니다.
