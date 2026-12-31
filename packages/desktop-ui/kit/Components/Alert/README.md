# Alert

중요한 상태와 사용자가 취할 수 있는 조치를 안내합니다. 제목은 라이브 영역으로 표시합니다. 오류의 의미를 색과 별개로 제목에 담으세요.

```blood
deskui.alert(mut v, "retry", "저장 실패",
    "남은 공간을 확인하세요.", .Destructive, theme)
```

- `tone` (`AlertTone`) Info, Success, Warning, Destructive
- `detail` (`str`) 사용자가 할 수 있는 조치를 함께 알려 줍니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/alert)
