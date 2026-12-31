# Button

```blood
deskui.button(mut v, "save", "저장", .{ kind: .Primary }, theme, Msg.Save)
```

`ui.kit.ButtonStyle`의 기본값은 `.Secondary`, `.Md`이며 글자에 맞춰 폭을 정한다.
중요한 작업에는 `.Primary`, 보조 작업에는 `.Ghost`, 위험한 작업에는 `.Danger`를 쓴다.
`fill: true`는 가로 공간을 채운다. `disabled: true`는 접근성에 비활성을 알리고 메시지 경로를 만들지 않는다.
