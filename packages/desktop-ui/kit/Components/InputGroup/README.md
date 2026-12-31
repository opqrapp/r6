# InputGroup

주소의 일부만 편집하고 같은 테두리 안에 동작을 배치합니다.

```blood
deskui.input_group(mut v, "host", "주소", host,
    "https://", ".com", theme, edit, clear_button)
```

`prefix`와 `suffix`는 복사·붙여넣기 대상에서 제외됩니다. 편집 메시지는 `host.apply_change(change)`로 반영하고 추가 버튼은 별도로 처리합니다.
