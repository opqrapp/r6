# Pagination

번호로 원하는 페이지를 열고 앞뒤로 이동합니다.

```blood
deskui.pagination(mut v, "pages", page, count,
    theme, |page| .Go { page })
```

page_count로 전체 쪽 수를 계산하고 page_number로 현재 번호를 유효 범위 안에 맞춥니다. 한 번에 최대 다섯 번호를 표시하며 이전·다음 버튼은 경계에서 비활성화됩니다.

- `current` (`u64`) 첫 페이지 번호는 1입니다.
- `count` (`u64`) 페이지가 없으면 컨트롤을 숨깁니다.
