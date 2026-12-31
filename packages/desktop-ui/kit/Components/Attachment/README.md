# Attachment

파일의 이름, 크기, 업로드 상태와 동작을 한 줄에 모읍니다. 파일을 고르거나 전송하는 일과 제거 여부는 호출한 앱에서 결정합니다. 업로드율은 0부터 1까지입니다.

```blood
deskui.attachment(mut v, "file", .{
    name: "노트.pdf", metadata: "PDF · 820 KB"
}, theme) { mut v =>
    deskui.button(mut v, "remove", "제거", .{}, theme, .Remove)
}
```

- `preview` (`ui.ImageId`) 이미지가 없을 때 문서 아이콘을 씁니다.
- `status` (`UploadStatus`) Ready, Uploading, Failed 상태를 표시합니다.

[갤러리 예제](../../../gallery/Display/examples.blood) · [shadcn/ui](https://ui.shadcn.com/docs/components/base/attachment)
