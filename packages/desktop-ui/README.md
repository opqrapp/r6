# Desk UI

Blood로 만든 데스크톱 앱에서 쓰는 공통 컴포넌트 모음이다. [라이브러리](kit/package.blood)의 패키지 이름은 `deskui`다. [갤러리](gallery/main.blood)는 같은 워크스페이스에서 이 패키지를 사용하는 예제 앱이다. 닷빔 계정이나 문서, 동기화 서버를 사용하지 않는다.

[전체 컴포넌트 68종](CATALOG.md)에서 사용법과 소스를 찾을 수 있다. [shadcn/ui의 All Components](https://ui.shadcn.com/docs/components) 66종에 Form과 Sonner를 더했다. 컴포넌트의 역할과 조작을 Blood로 구현했으며 React, CSS, 브라우저 런타임을 사용하지 않는다. Blocks와 AI Elements는 공식 사이트에서 별도로 관리하는 목록이다.

## 닷빔에서 사용하기

**설정 → 화면 → UI 스타일**에서 **기본**, **macOS**, **Figma UI3**를 고른다. 처음에는 닷빔의 기존 색을 쓰는 기본 스타일이다. 이 Mac에서 창끼리 선택을 공유하고 다음 실행에도 복원한다. 문서, 워크스페이스, 화면 모드와 야간 집필 설정에는 영향을 주지 않는다. **보기 → UI 컴포넌트 둘러보기**에서도 선택한 스타일을 확인할 수 있다. 둘러보기에서 바꾼 예제 값과 밝기는 저장하지 않는다.

| 위치 | 역할 |
| --- | --- |
| [kit](kit) | Blood `ui.View`에 선언하는 `deskui` 컴포넌트와 공통 테마, 배치와 상호작용을 제공한다. |
| [gallery](gallery) | `deskui` 예제 앱이다. 닷빔의 설정을 읽거나 쓰지 않는다. |

닷빔과 갤러리는 같은 `deskui`와 Blood UI 버전을 쓴다. [닷빔의 화면 선언](../../apps/desktop/BloodUI/Scene/desktop_view.blood)에서 갤러리와 같은 버튼, 체크박스, 라디오, 스위치, 키캡과 배지를 만든다. 편집기처럼 이미 글자 위치와 줄바꿈을 계산한 영역은 `View.paint_text`와 `View.paint_rect`로 표현한다.

## 갤러리 빌드

Apple Silicon Mac에서 Xcode 또는 Command Line Tools와 Blood 0.0.27을 사용한다. 저장소 루트에서 실행한다. 처음에는 Blood가 잠금 파일에 있는 외부 패키지를 내려받는다.

```sh
./packages/desktop-ui/build.sh
```

빌드가 끝나면 `packages/desktop-ui/dist/Desk UI.app`을 Finder에서 열 수 있다. 왼쪽 목록에서 컴포넌트를 선택하면 미리보기와 Blood 호출 예제, 주요 속성을 볼 수 있다. 이름, `input_otp` 같은 함수 이름 또는 한국어 설명으로 검색한다. 사용 예제의 복사 버튼은 현재 예제의 호출 코드를 시스템 클립보드에 쓴다. 상단의 스타일과 화면 모드를 바꾸면 같은 예제에서 세 스타일을 비교할 수 있다. 초기화는 현재 예제에만 적용한다. 창을 닫으면 상태가 사라진다.

| 예제 | 직접 확인할 동작 |
| --- | --- |
| [Button](kit/Components/Button/README.md) | 저장 횟수를 확인한다. 잠근 뒤 저장을 눌러도 횟수가 늘지 않는다. |
| [Badge](kit/Components/Badge/README.md) | 128개를 99+로 표시한다. 모두 읽으면 숫자가 사라진다. |
| [Input](kit/Components/Input/README.md) | 한글과 이모지를 입력하고 선택, 붙여넣기, 실행 취소와 지우기를 시험한다. |
| [Switch](kit/Components/Switch/README.md) | 설정 이름이나 스위치를 클릭한다. 키보드에서는 Tab으로 이동해 Space로 전환한다. |
| [Select](kit/Components/Select/README.md) | 목록을 열고 방향키로 이동한다. 비활성 항목을 건너뛰며 Return은 확정하고 Esc는 취소한다. |
| [Combobox](kit/Components/Combobox/README.md) | 지역을 검색하고 방향키와 Return으로 고른다. Esc로 취소해 이전 값을 확인한다. |
| [Chart](kit/Components/Chart/README.md) | 막대·선·영역·원·레이더·방사형 중 하나를 고른 뒤 그래프와 범례로 값을 선택한다. |
| [Data Table](kit/Components/DataTable/README.md) | 열 제목을 눌러 정렬하고 ‘검토’로 검색한다. 필터를 비워 다음 쪽으로 이동한다. |
| [Dialog](kit/Components/Dialog/README.md) | 대화상자에서 스위치를 바꾸고 Esc로 닫아 실행 버튼으로 포커스가 돌아오는지 확인한다. |
| [Message Scroller](kit/Components/MessageScroller/README.md) | 이전 대화로 이동하고 메시지를 추가한다. 읽던 위치가 유지되는지 확인한 뒤 최신 대화로 이동한다. |
| [Questionnaire](kit/Components/Questionnaire/README.md) | 선택과 직접 입력을 번갈아 사용하고 이전 단계의 답을 수정한다. |

## 스타일과 화면 모드

갤러리는 **macOS · 시스템**으로 시작한다. 상단에서 **기본 / macOS / Figma UI3**와 **시스템 / 라이트 / 다크**를 독립적으로 고른다. 좌우 방향키로도 선택할 수 있다. 전환해도 검색어, 입력 값과 현재 예제를 유지한다. 설정은 창을 닫을 때까지만 유지한다.

- **기본**은 기존 `Theme.Light`와 `Theme.Dark`를 쓴다.
- **Figma UI3**는 회색 캔버스와 고정 패널, 파란 선택 영역, 보라색 컴포넌트 표시와 24pt 컨트롤을 쓴다. 시스템 강조색을 바꿔도 UI3의 색은 유지한다.
- **macOS**는 중성 배경과 시스템 강조색을 사용한다. 버튼과 입력창의 기본 높이는 26pt이며 팝업 선택기, 스위치, 체크박스, 라디오 버튼, 토글, 탭과 사이드바의 형태와 간격도 달라진다. 글자와 배경이 잘 구분되도록 강조색 밝기를 보정한다. Slider는 Blood 기본 슬라이더의 모드별 색을 쓴다.
- **시스템**은 macOS의 화면 모드를 따라간다. 라이트나 다크를 고르면 해당 밝기를 유지한다. 갤러리는 [AppKit 호스트](gallery/Appearance/System.m)에서 [시스템 모드](https://developer.apple.com/documentation/appkit/nsapplication/effectiveappearance)와 [강조색](https://developer.apple.com/documentation/appkit/nscolor/controlaccentcolor)을 읽고 [창 제목 막대와 본문](gallery/Appearance/system.blood)을 함께 갱신한다. 시스템 설정에는 쓰지 않는다.

컨트롤은 Blood가 그린다. 키트는 AppKit에 직접 접근하지 않는다. 다른 앱은 [ThemeSettings](kit/Themes/settings.blood)에 선택을 보관하고 시스템 설정이 바뀌면 새 값으로 `resolve`를 호출한다. 아래 예제는 어두운 화면과 파란색 강조색을 전달한다.

```blood
let settings = deskui.ThemeSettings { style: .MacOS, appearance: .System }
let system = deskui.SystemAppearance { dark: true, accent: 0x0a84ff }
let theme = settings.resolve(system)
deskui.button(mut v, "save", "저장", .{ kind: .Primary }, theme, .Save)
```

이미 `Theme`이나 `ThemeStyle`을 직접 분기하는 앱은 `.MacOS`와 `.Figma`를 처리한다. 밝기만 필요하면 `theme.is_dark()`를 쓴다. `Palette`를 직접 생성하면 `control_mark`에 스위치 손잡이 색을 지정한다.

### Figma UI3

[Figma의 UI3 설계 설명](https://www.figma.com/blog/our-approach-to-designing-ui3/)과 [플러그인 색상 변수](https://developers.figma.com/docs/plugins/css-variables/)를 참고해 만든 Blood 스타일이다. [공개 플러그인 템플릿의 치수 예시](https://bromso.github.io/figma-plugin-template/docs/guides/theming)를 참고하고 한글 가독성과 글자 대비에 맞춰 조정했다. Figma 파일이나 계정 연결 없이 동작한다.

```blood
let settings = deskui.ThemeSettings { style: .Figma, appearance: .System }
let theme = settings.resolve(system)
deskui.button(mut v, "save", "저장", .{ kind: .Primary }, theme, .Save)
deskui.input(mut v, "title", "제목", s.title, theme, |move change| .Edit { change: move change })
```

- [팔레트](kit/Themes/figma.blood)의 `surface`는 패널, `bg`는 입력 배경, `wash`는 선택 영역이다. `theme.component_color()`로 컴포넌트 이름과 아이콘을 구분한다.
- [버튼](kit/Tokens/controls.blood)은 크기별로 20·24·32pt다. 스위치는 24×14pt, 체크박스와 라디오 표시는 14pt이고 행 전체를 눌러 전환한다. 탭과 선택 컨트롤은 즉시 전환한다. 메뉴는 불투명한 표면과 짧은 그림자를 쓴다.
- `theme.font(.Body)`는 12pt 글자와 16pt 줄 높이를 쓴다. 글꼴과 아이콘은 Blood의 시스템 자원을 사용한다. Textarea는 포인터와 글자 위치를 같은 기준으로 계산하도록 13pt를 유지한다. Slider는 Blood의 밝기별 기본 색을 쓴다.

### macOS의 눌림과 전환

갤러리의 macOS 스타일에서 다음 동작을 비교할 수 있다.

- **Button · Toggle · Select**를 누르면 위쪽 하이라이트가 아래로 옮겨 가고 그림자가 짧아진다. 놓으면 천천히 돌아온다. 버튼의 위치와 클릭 영역은 고정된다. 누른 채 버튼 밖으로 나갔다가 다시 들어와도 손을 뗀 위치에 따라 한 번만 실행한다.
- **Switch**는 이동 중에 손잡이가 최대 2pt 늘어난다. 다시 누르면 움직이던 위치에서 방향을 바꾼다. **Tabs**는 선택 표시만 이동한다.
- 메뉴와 팝오버는 흐린 배경, 얇은 테두리와 그림자로 본문에서 구분한다. 열리는 첫 프레임부터 항목을 선택할 수 있다.

macOS에서 [동작 줄이기](https://developer.apple.com/documentation/appkit/nsworkspace/accessibilitydisplayshouldreducemotion)를 켜면 갤러리는 이동을 생략하고 로딩 예제의 반복 애니메이션을 멈춘다. [투명도 줄이기](https://developer.apple.com/documentation/appkit/nsworkspace/accessibilitydisplayshouldreducetransparency)는 메뉴와 팝오버의 배경을 불투명하게 한다. 두 설정은 화면 모드와 무관하다.

다른 앱은 `SystemAppearance`에 `reduce_motion`과 `reduce_transparency`를 전달한다. [갤러리의 이벤트 루프](gallery/Appearance/system.blood)처럼 창마다 테마를 보관하고 입력 처리 후 그리기 전에 [누름 상태](kit/Behaviors/Press/press.blood)를 갱신한다. `sync_press`를 생략하면 버튼은 Blood의 기본 누름 색을 쓴다.

```blood
// 창을 만들거나 설정이 바뀔 때
state.theme = state.settings.resolve(system)
scene.prefer(system.motion_preference())

// 매 프레임 입력을 처리한 뒤, scene.step_host_with 호출 직전
state.theme.sync_press(mut scene)
```

## 다른 앱에서 사용하기

[워크스페이스](workspace.blood)는 `kit`과 `gallery`로 구성한다. [갤러리의 의존성 선언](gallery/package.blood)처럼 같은 워크스페이스에 있는 앱이 `deskui`를 경로로 참조하고, 화면과 입력을 처리하는 `ui`를 직접 선언한다. 앱을 추가하면 공통 상위 폴더에서 사용하는 패키지와 앱을 모두 워크스페이스 멤버로 지정한다. Blood에서 별도 워크스페이스 사이의 `.Path` 참조는 허용되지 않는다.

앱은 상태를 소유하고 동작을 자신의 메시지 타입으로 연결한다. 키는 표시 이름이 바뀌어도 유지하고 같은 부모 안에서 중복되지 않게 한다. 아래 호출을 포함한 예제는 [미리보기](gallery/Components/examples.blood)와 [메시지 처리](gallery/main.blood)에서 확인할 수 있다.

```blood
deskui.button(mut v, "save", "저장", .{ kind: .Primary }, theme, .Save)
deskui.switch(mut v, "alerts", "일정 알림", s.notifications, theme, .ToggleNotifications)
```

- [Tokens](kit/Tokens/scale.blood)는 간격, 모서리 반경과 글자 크기를 정의한다. [Themes](kit/Themes/theme.blood)에서 `deskui.Theme.Light.palette()`와 `deskui.Theme.Dark.palette()`로 의미별 색상을 얻는다.
- [Focus](kit/Behaviors/Focus/focus.blood)는 렌더링 없이 이전·다음 항목의 키를 찾는다. [SelectState](kit/Components/Select/select_state.blood)는 탐색 중인 항목과 확정한 항목을 구분한다.
- [Components](kit/Components)는 `ui.View`에 컨트롤을 그린다. `ui.kit`의 버튼 옵션과 [공통 컨트롤](kit/Tokens)의 상태별 모양, 치수를 사용한다.

[폼과 입력](gallery/Forms/examples.blood), [오버레이](gallery/Overlays/layer.blood), [데이터](gallery/Data/preview.blood), [표시 요소](gallery/Display/examples.blood)의 예제를 참고한다. 대화상자와 시트는 창의 최상위 스택에 배치한다. 복사, 파일 전송, 예약된 알림 만료 등 외부 작업은 사용하는 앱이 담당한다.

### 데스크톱에서의 차이

- Native Select는 Blood의 목록과 키보드 탐색을 사용한다. 메뉴를 열지 않고 방향키로 값을 바꿀 수 있다. Select가 펼쳐진 상태에서는 Tab 한 번으로 목록을 닫고 다음 Tab으로 포커스를 옮긴다.
- Textarea는 줄 단위로 입력, 선택과 실행 취소를 관리한다. 여러 줄 붙여넣기와 줄 나누기를 지원한다. 자동 줄바꿈과 여러 줄에 걸친 드래그 선택은 지원하지 않는다.
- Chart는 음이 아닌 정수 값을 한 번에 최대 12개 표시한다. 더 긴 자료는 페이지나 기간으로 나눠서 전달한다.
- Data Table에는 문자열 정렬, 검색, 페이지 이동과 단일 행 선택이 있다. Message Scroller는 메시지 단위로 스크롤하고 고유 키로 읽던 위치를 보존한다.
- Typography는 Blood의 활자 크기와 행간을 정한다. HTML이나 마크다운 해석은 사용 앱이 맡는다.

### 닷빔처럼 기존 창에 넣기

갤러리와 닷빔은 창마다 `ui.Scene`을 유지한다. [닷빔의 장면 갱신](../../apps/desktop/BloodUI/Scene/view_scene.blood)은 `Theme.sync_press`와 `Scene.step_with`를 사용해 버튼의 눌림과 복귀, 스위치, 체크박스와 라디오 버튼을 갤러리와 같은 시점에 계산한다. 닷빔은 AppKit의 화면 갱신 신호를 받고 장면과 편집기의 움직임이 모두 끝나면 갱신을 멈춘다. 탭 미리보기는 움직임을 끈 별도 장면이다.

[창 배치](../../apps/desktop/BloodUI/Shell/shell_layout.blood)와 [클릭 판정](../../apps/desktop/BloodUI/Components/view_picking.blood)은 `ui.View`에 선언한 영역을 `ui.engine.place`로 배치한다. [Metal 연결 코드](../../apps/desktop/BloodUI/Scene/view_surface.blood)는 갤러리와 같은 그림자, 그라디언트, 테두리와 배경 흐림을 문서와 겹침 순서에 맞춰 제출한다. AppKit이 창과 입력기를 맡고 닷빔이 글자 위치, 문서 선택과 드래그 상태를 관리한다.

닷빔은 Blood 모듈을 정적 라이브러리로 빌드한다. [패키지 준비 스크립트](../../apps/desktop/BloodUI/renderer.sh)는 잠금 파일과 일치하는 의존성을 임시 워크스페이스로 복사한다. 이 복사본에서만 macOS 창과 프레임워크 링크 설정을 분리한다. 최종 실행 파일을 만들 때 닷빔의 네이티브 호스트와 같은 버전의 Metal 코드를 직접 링크한다. 의존성을 올릴 때는 임시 패키지 선언과 글꼴 단위, 이미지와 클립의 전달 규약을 함께 확인한다.

## 검증

```sh
./packages/desktop-ui/build.sh --test
```

패키지 검사, 린트, 창을 열지 않는 단위·통합 테스트와 갤러리 실행 파일 컴파일을 수행한다. 저장소의 `./script/test.sh --no-ui`에도 이 과정이 포함된다. [갤러리 검사](gallery/gallery_tests.blood)는 가상 입력과 글꼴 측정 대역을 사용한다. 실제 macOS 한글 조합과 후보창 위치, VoiceOver 낭독, 화면의 글자와 색상은 별도로 확인한다.
