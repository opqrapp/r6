# 패널의 상태 전이와 목록

한 화면의 모델과 메시지는 그 화면이 소유한다. 같은 창에서 두 패널이 열려도 서로의 메시지나 응답을 보관하는 공용 큐는 없다. [화면 선언](../../Components/Panel/README.md), [메시지 전달](dispatch.blood), [목록 계산](panel_list.blood)은 각각 필요한 부분만 쓸 수 있다.

## 메시지를 처리하는 순서

1. 호출자가 모델과 메시지, 상태를 갱신하는 함수와 효과를 실행하는 함수를 `dispatch_panel`에 전달한다.
2. `update`는 전달받은 상태를 제자리에서 바꾸고 효과를 하나 반환한다. 저장소 호출처럼 외부에 의존하는 동작은 `run`에서 수행한다.
3. `run`이 반환하는 `PanelStep<Msg>`가 다음 동작을 결정한다.

| 반환값 | 동작 |
| --- | --- |
| `.Finish(ok)` | 처리 여부를 반환하고 끝낸다. 앞선 단계가 수락된 경우에는 true를 반환한다. |
| `.Next(reply)` | 응답을 다음 메시지로 전달한다. 처리 여부는 다음 단계가 결정한다. |
| `.Accepted(reply)` | 현재 메시지의 처리를 기록한 뒤 응답을 전달한다. 후속 단계가 응답을 무시해도 현재 처리는 유효하다. |

같은 호출에서 최대 32번까지 갱신한다. 한도를 초과하면 다음 메시지를 버리고 false를 반환한다. 이미 갱신한 상태는 유지된다. 작업자 응답을 기다릴 때는 현재 호출을 끝낸다. 응답이 도착하면 새 호출을 시작하고 요청 식별자의 유효성을 화면에서 확인한다.

[단축키 검색](../../../../../apps/desktop/BloodUI/Scene/shortcut_search.blood)은 저장소의 개정 번호를 읽어 모델에 돌려준다.

```blood
deskui.dispatch_panel(mut s, ShortcutFilterMsg.Request,
    |mut model, move msg| update_shortcut_filter(mut model, msg, value, previous),
    |mut _model, move effect| match effect {
        .ReadRevision => .Next(.Revision(Store.shortcut_revision()))
        .Finish(ok) => .Finish(ok)
    })
```

[전체 검색](../../../../../apps/desktop/BloodUI/Scene/search_effects.blood)처럼 편집기와 연동할 때는 호출자가 호스트에서 해당 모델과 문맥만 꺼내 상태 전이 함수에 전달한다. 저장소와 입력기 연결도 호출자가 맡는다.

## 보이는 행만 그리기

- 평평한 목록은 `panel_window`에 항목 수, 영역 높이, 행 높이와 오프셋을 넘긴다. `reveal`에 원본 인덱스를 넘기면 해당 항목이 보일 만큼만 이동한다. 사용자가 직접 스크롤할 때는 `.None`을 넘긴다.
- 제목이 있으면 `grouped_panel_window`에 각 항목 앞에 제목이 있는지 판정하는 함수를 추가한다. 오프셋은 제목을 포함한 표시 위치이고 `reveal`은 원본 인덱스다. 제목 수를 세기 위해 전체 항목을 한 번 살핀다.
- 같은 항목 수와 같은 판정 함수를 `visit_panel_rows`에 넘긴다. 그리기 함수는 보이는 칸마다 원본 인덱스, `.Heading` 또는 `.Item`, 창 안의 칸 번호를 받는다. 제목과 그 아래 첫 항목은 원본 인덱스가 같다. 행 높이는 양의 유한한 값이어야 한다.

- [행 높이가 다른 목록](variable_rows.blood)은 `panel_page_begin(end, viewport, height)`으로 마지막 페이지나 선택 행이 들어가는 첫 위치를 구한다. `end`는 페이지 다음 위치다. `panel_page_end(first, total, viewport, height)`는 첫 위치부터 완전히 들어가는 행의 다음 위치를 반환한다. 두 함수의 `height`는 같은 표시 인덱스에서 같은 양의 유한한 높이를 돌려줘야 한다.

[가변 높이 검사](variable_rows_tests.blood) · [메시지 순서와 순환 방지 검사](dispatch_tests.blood) · [오프셋과 그룹 검사](panel_list_tests.blood)
