# Resizable

구분선을 드래그해 두 영역의 폭을 조절합니다.

```blood
deskui.resizable(mut v, "split", state, theme,
    |event| .Resize { event }, left, right)
```

높이가 정해진 컨테이너 안에서 양쪽 본문 콜백을 연결합니다. ResizeState.apply가 드래그 시작점과 취소를 처리합니다. 구분선에 포커스를 두고 방향키로 폭을 바꾸거나 Space로 가운데에 맞춥니다.

- `width` (`f32`) 구분선을 포함한 전체 너비입니다.
- `minimum` (`f32`) 양쪽 영역이 유지할 최소 너비입니다.
