# Spinner

완료 시점을 알 수 없는 작업의 진행 상태를 표시합니다. 타이머는 앱에서 관리합니다. 작업이 끝나거나 화면을 떠나면 갱신을 중단합니다. 동작 줄이기 모드에서는 한 프레임을 유지하세요.

```blood
deskui.spinner(mut v, "loading", "불러오는 중", 32.0,
    phase, theme)
```

- `phase` (`f32`) 한 바퀴를 0부터 1까지 표현합니다.
- `label` (`str`) 생략하면 장식용으로 처리합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/spinner)
