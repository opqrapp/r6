# Avatar

프로필 사진을 보여 주고 사진이 없으면 이니셜로 대체합니다. 이미지에는 정사각형으로 자른 사진을 권장합니다. name에 화면 읽기 프로그램이 전달할 이름을 넣으세요.

```blood
deskui.avatar(mut v, "me", .{
    name: "안시온", initials: "시온", diameter: 36.0
}, theme)
```

- `image` (`ui.ImageId`) 앱이 등록한 이미지입니다.
- `initials` (`str`) 빈 문자열이면 사람 아이콘을 사용합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/avatar)
