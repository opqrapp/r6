# Scrollbar

편집기나 목록의 오른쪽 가장자리에 겹쳐 그리는 세로 스크롤 손잡이다. 스크롤 위치와 입력은 화면이 소유한다. [구현](scrollbar.blood)과 [검사](scrollbar_tests.blood)를 참고한다.

```blood
let .Some(thumb) = deskui.scrollbar_thumb(height, visible, total, offset) else { return }
// 트랙 상단에서 thumb.y만큼 내려온 위치에 배치한다.
v.col("position", ui.Box.fixed(deskui.SCROLLBAR_WIDTH.to_f32(), thumb.h.to_f32())) { mut v =>
    deskui.scrollbar(mut v, "bar", state, theme)
}
```

- 첫 인수는 트랙 높이(pt)다. 나머지 세 인수는 pt나 행 수 중 같은 단위를 사용한다. 내용이 다 보이거나 손잡이가 이동할 공간이 없으면 결과는 `.None`이다.
- 오른쪽에서 `SCROLLBAR_INSET`(3pt)을 띄운다. 4pt 손잡이가 안쪽으로 8pt까지 넓어진다. 시각적 너비와 별개로 화면에서 `SCROLLBAR_TRACK`(12pt) 영역의 입력 우선순위를 정한다.
- `deskui.ScrollbarState`는 휠이나 트랙 접근 시 `.Visible`, 손잡이 호버와 드래그 중에는 `.Expanded`, 이탈 후 잠시 멈추면 `.Hidden`을 쓴다. 내용이 넘치는 동안에는 숨겨져도 같은 키로 매 프레임 선언해야 서서히 나타나고 사라진다. 동작 줄이기를 설정한 장면에서는 즉시 전환한다.
- 드래그를 지원하는 화면에서 손잡이를 눌렀다면 `thumb.press(pointerY)`의 결과를 저장한다. 드래그 중에는 현재 손잡이의 `thumb.drag_fraction(height, pointerY, grip)`에 최대 스크롤 거리를 곱한다. 두 호출 모두 트랙 상단 기준의 포인터 좌표를 사용한다.
- 기본값인 `.Linear`는 Metal처럼 선형 RGB에서 색을 합성할 때 쓴다. sRGB에서 합성하는 텍스트 창에서는 마지막 인수로 `.SRGB`를 넘겨 같은 명암을 유지한다.
- 손잡이는 별도 포커스를 받지 않는다. 기존 스크롤 영역에서 키보드 입력과 접근성 동작을 처리한다.
