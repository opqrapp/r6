# 전체 검색에서 공통 패널을 추출한 결과

비교 기준은 [검색 전용 MVU](search-panel.md)다. 최초 구현에서 이미 상태 전이와 효과가 분리돼 있었다. 이번에 여러 화면에서 반복되는 선언 타입, 배치, 명령 연결, 가시 행 계산과 메시지 전달을 공통화했다.

## 제품 코드의 크기

| 범위 | 추출 전 | 추출 후 | 감소 |
| --- | ---: | ---: | ---: |
| [헤더](../../apps/desktop/BloodUI/Shell/search_view_header.blood) | 166 | 71 | 95줄 (57.2%) |
| [목록](../../apps/desktop/BloodUI/Shell/search_view_list.blood) | 103 | 46 | 57줄 (55.3%) |
| 위 두 파일 합계 | 269 | 117 | 152줄 (56.5%) |
| 위 두 파일을 포함한 Shell 7개 | 981 | 795 | 186줄 (19.0%) |
| Scene 15개 | 1,587 | 1,584 | 3줄 (0.2%) |
| 전체 검색 22개 | 2,568 | 2,379 | 189줄 (7.4%) |

`apps/desktop/BloodUI` 아래에서 `Shell/find_*.blood`, `Shell/search_view_*.blood`, `Scene/find*.blood`, `Scene/search_*.blood`를 같은 파일 집합으로 비교했다. 빈 줄과 주석을 포함하고 `*_tests.blood`를 뺐다. 검색 서비스와 다른 기능이 함께 쓰는 파일은 이 22개에 포함하지 않았다.

[Desk UI의 패널 선언](../../packages/desktop-ui/kit/Components/Panel/README.md)과 [공통 동작](../../packages/desktop-ui/kit/Behaviors/Panel/README.md)에 171줄, [앱 연결부](../../apps/desktop/BloodUI/Components/README.md#패널을-선언할-때)에 166줄이 추가됐다. 단축키 검색과 즐겨찾기의 순증은 13줄이다. 라이브러리를 포함한 전체 실행 코드는 테스트·갤러리·문서를 제외하고 **161줄 증가**했다.

## 실제 코드 비교

이전에는 결과, 대체 목록, 빈 기록을 그리는 분기가 제품 함수에 들어 있었다.

```blood
priv fn find_list(mut f: ShellFrame, s: Shell, r: Box) {
    let list = search_list_view(s.find, !s.results.is_empty(), r)
    if !list.notice.is_empty() {
        let notice = area(r.x + PANEL_TEXT_X, r.y, r.w - 2.0 * PANEL_TEXT_X, FIND_TOOL_HEIGHT)
        caption(mut f, notice, list.notice, navigation_size(f.style, PANEL_BODY_SIZE), BROWSE_NOTE, false, false)
    }
    match list.body {
        .Empty => {}
        .Choices => panel_list(mut f, s, list.rect, shell_choices(s), 3)
        .HistoryHint => side_hint(mut f, list.rect, "검색 기록이 없습니다")
        .Rows => find_rows(mut f, s, list.rect)
    }
}
```

이제 검색은 안내와 빈 기록 문구를 선언하고 결과 행을 그릴 함수를 연결한다. [공통 목록](../../apps/desktop/BloodUI/Components/panel_list.blood)이 안내 위치와 대체 목록의 표시 순서를 결정한다.

```blood
priv fn search_list_view(state: SearchState, has_choices: bool, r: Box) -> PanelListView {
    let notice = if state.pending { "검색 중…" } else { state.notice.clone() }
    let hint = if state.history { "검색 기록이 없습니다" } else { "" }
    panel_list_view(r, move notice, find_notice_height(state), !state.rows.is_empty(), has_choices, move hint)
}

priv fn find_list(mut f: ShellFrame, s: Shell, r: Box) {
    let list = search_list_view(s.find, !s.results.is_empty(), r)
    draw_panel_list(mut f, s, list, .Search, |mut frame, rect| find_rows(mut frame, s, rect))
}
```

검색은 `PanelHeader<SearchIntent>`에 버튼의 동작과 활성 조건을 선언한다. 선택 상태, 검색 취소와 티켓 검사는 검색이 계속 담당한다. [단축키](../../apps/desktop/BloodUI/Shell/shortcut_list.blood)는 입력 필드와 [효과 처리](../../apps/desktop/BloodUI/Scene/shortcut_search.blood)를 재사용했다. [즐겨찾기](../../apps/desktop/BloodUI/Shell/pin_list.blood)는 가시 범위와 스크롤바만 사용한다. 짧은 동기 작업을 메시지와 효과로 분리하면 단축키의 개정 번호 확인처럼 코드가 늘 수도 있다.

## 성능 확인

동일한 [릴리스 측정 코드](../../script/performance/search_panel/compare.py)를 두 버전에 연결했다. [측정 환경과 동작](search-panel.md)은 유지하고, 전후 실행 순서를 바꿔 가며 12쌍을 측정했다. 각 프로세스에서 30회 예열하고 300회 측정했다. 버전별로 작업마다 3,600개를 모았다. 모든 초기 화면의 컨트롤 레이블, 위치, 상태, 명령과 각 반복의 출력 개수 및 선택 결과가 일치했다.

| 작업 (µs) | 이전 p50 | 이후 p50 | 이전 p95 | 이후 p95 |
| --- | ---: | ---: | ---: | ---: |
| 500건의 처음 | 18.88 | 19.17 | 24.42 | 25.62 |
| 500건의 끝 | 19.88 | 19.79 | 24.08 | 24.38 |
| 좁은 폭 | 17.75 | 18.08 | 21.38 | 22.29 |
| 기록 | 13.38 | 13.42 | 15.12 | 15.33 |
| CPU 장면 구성 | 55.58 | 55.92 | 63.96 | 64.88 |
| 결과 이동 | 3.00 | 3.08 | 4.04 | 4.29 |
| 검색어 변경 | 4.12 | 4.17 | 6.75 | 7.00 |
| 필터 변경 전체 | 4,305.50 | 4,296.56 | 4,549.46 | 4,561.88 |
| 그중 요청 | 2.83 | 2.83 | 4.83 | 4.75 |
| 그중 응답 | 24.46 | 24.50 | 29.54 | 29.88 |
| 그중 레이아웃 | 4,213.94 | 4,204.58 | 4,429.58 | 4,433.46 |

두 번의 예비 측정은 다른 프로세스의 빌드와 겹쳤다. 필터 변경 p95가 첫 6쌍에서 4.836 → 6.074ms, 다음 12쌍에서 16.413 → 11.181ms로 방향까지 달라졌다. 위 표는 세 번째 측정이다. 외부 프로세스 CPU 사용률 합계가 300% 이하일 때 시작하고 약 0.45초 간격으로 관찰해 350%를 넘은 전후 쌍은 통째로 다시 측정했다. 코어 하나를 100%로 계산했다. 작업 자체의 수행 시간은 표본 선택 기준에 쓰지 않았다.

측정은 CPU 비용의 비교다. 필터 변경에는 20건의 고정 응답을 사용했고, 실제 검색 작업자와 네트워크, 입력기, GPU 제출과 화면 표시는 제외했다.
