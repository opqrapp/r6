# dotbeam · 닷빔

![닷빔 앱 아이콘, 한영 로고와 색상표](dotbeam.png)

## 이름과 서체

| 이름 | 표기 | 로고 서체 |
| --- | --- | --- |
| 영문 | **dotbeam** (모두 소문자) | [DM Sans](https://fonts.google.com/specimen/DM+Sans) Bold |
| 한글 | **닷빔** | [나눔스퀘어 네오](../../apps/desktop/Vendor/NanumSquareNeo/LICENSE) Bold |

로고는 글자의 윤곽선을 SVG에 담아 서체를 설치하지 않아도 같은 모양으로 보인다.

- 앱 메뉴와 기본 앱 정보 창에는 **닷빔**을 쓴다.
- Finder와 영어 제품명은 **dotbeam**으로 표기한다. 개발용에는 `Dev` 또는 `Dev Sync`를 붙인다. 추가 워크트리에서는 표시 이름에 폴더명도 덧붙인다.
- 정식과 베타 패키지는 모두 [`/Applications/dotbeam.app`](../desktop-release.md#기존-정식-앱에서-전환하기)에 설치한다. 기존 문서와 계정을 계속 쓸 수 있도록 `.r6`, `.r6workspace`, `r6://` 계열 링크, 번들 ID, 저장 위치, 키체인, 실행 파일과 업데이트 주소를 유지한다.

## 점과 빛

[C · 오른쪽 빛](icon.svg)은 코발트 바탕에 개요의 첫 불릿을 흰 점으로 그린다. 점 옆에서 시작한 흰 선은 오른쪽 가장자리까지 이어지며 끝에서만 청록빛이 은은하게 퍼진다.

1024 × 1024 좌표계에서 점의 중심은 (294, 512), 반지름은 58이다. 점과 선 사이의 간격은 40이다. 두께 60인 선은 x=392에서 둥글게 시작한다. 선의 오른쪽 끝은 바탕 너머까지 연장한 뒤 아이콘 경계인 x=924에서 자른다. 빛은 이 경계 안쪽에만 머문다.

한영 로고와 독립 심볼은 단색으로 쓴다. 바탕의 경계가 없는 곳에서는 선 양쪽을 둥글게 마감한다.

| 색상 | 값 | 용도 |
| --- | --- | --- |
| 코발트 | `#2650E1` | 아이콘 바탕, 밝은 배경의 심볼 |
| 흰색 | `#FFFFFF` | 아이콘의 점과 선, 어두운 배경의 로고 |
| 청록빛 | `#22DFFF` | 아이콘 오른쪽 가장자리의 빛 번짐 |
| 짙은 남색 | `#100F4B` | 밝은 배경의 글자, 개발용 띠의 글자 |
| 하늘색 | `#52D8FF` | 개발용 아이콘 하단 띠 |

| 용도 | 밝은 배경 | 어두운 배경 |
| --- | --- | --- |
| 심볼 | [코발트](symbol-navy.svg) | [흰색](symbol.svg) |
| 한글 로고 | [닷빔](logo-ko-navy.svg) | [닷빔](logo-ko-sky.svg) |
| 영문 로고 | [dotbeam](logo-en-navy.svg) | [dotbeam](logo-en-sky.svg) |
| 한글 글자만 | [남색](wordmark-navy.svg) | [흰색](wordmark-sky.svg) |

소개 자료에는 이름과 심볼을 함께 쓴다. 세로 공간이 넉넉한 표지에는 [세로 로고](stacked.svg)를 쓸 수 있다. 앱에서는 Dock, Finder와 기본 앱 정보 창에 아이콘이 표시된다. 로그인 창과 탐색기, 편집기에는 장식용 로고를 반복하지 않는다.

## 앱 아이콘

| 빌드 | SVG 원본 | 번들에 넣을 파일 |
| --- | --- | --- |
| 정식 및 베타 | [기본](icon.svg) | [AppIcon.icns](../../apps/desktop/Resources/Brand/AppIcon.icns) |
| Dev 및 Dev Sync | [128px 이상](icon-dev.svg) · [64px 이하](icon-dev-small.svg) | [AppIconDev.icns](../../apps/desktop/Resources/Brand/AppIconDev.icns) |

개발용에는 하늘색 하단 띠를 넣고 실제 이미지 폭이 128px 이상이면 `DEV`를 표시한다. 모서리를 자동으로 자르는 플랫폼에는 [정사각형 원본](icon-square.svg)을 쓴다. [구형 베타 아이콘과 비교 이미지](archive/)는 기록용이다.

원본을 바꾸면 해당 SVG를 16·32·128·256·512pt의 1배와 2배 PNG로 내보낸다. 예를 들어 `icon_32x32@2x.png`의 실제 폭은 64px다. 각 종류의 PNG 10개를 `.build/AppIcon.iconset`과 `.build/AppIconDev.iconset`에 담은 뒤 저장소 루트에서 변환한다.

```sh
for name in AppIcon AppIconDev; do
  iconutil --convert icns ".build/$name.iconset" --output "apps/desktop/Resources/Brand/$name.icns"
done
```

[리소스 복사 단계](../../script/desktop_resources.sh)에서 빌드에 맞는 아이콘 하나를 `AppIcon.icns`로 넣는다. [개발용 검사](../../Tests/WorktreeDev/run.sh)와 [배포용 검사](../../Tests/DesktopRelease/build.sh)에서 앱 이름과 번들에 복사한 아이콘을 확인한다.

## 편집 화면의 색과 글꼴

[Blood 테마](../../apps/desktop/BloodUI/Components/theme.blood)는 편집 화면에 사용하는 모래와 먹빛 계열의 색을 관리한다.

| 역할 | 밝은 화면 | 어두운 화면 | Blood 색상 키 |
| --- | --- | --- | --- |
| 본문·제목 | `#342F30` | `#EEE9DD` | `INK` |
| 로그인 바탕·탭 줄 | `#EEE9DD` | `#342F30` | `FOOTER` |
| 편집 면 | `#FFFEFB` | `#242122` | `CANVAS` |
| 탐색기 바탕 | `#F6F3EB` | `#2D2929` | `SIDEBAR` |
| 선택한 항목 | `#E7E0D1` | `#534C48` | `ROW_SELECTION` |
| 보조 글자·아이콘 | `#6C655E` | `#C6BDB0` | `SECONDARY` |
| 구분선 | `#E3DDD0` | `#554D49` | `BORDER` |

- **읽기와 접근성이 우선이다.** macOS의 대비 증가를 켜면 시스템 색상을 사용한다. 포커스, 텍스트 선택, 경고와 협업 표시 등 의미를 가진 색은 유지한다. 사용자가 선택한 야간 집필 테마의 짙은 녹색 편집 면도 유지한다.
- **본문과 메뉴**의 [기본 글꼴](../../apps/desktop/BloodUI/Native/Measure.m)은 한글에 [나눔스퀘어 네오](../../apps/desktop/Vendor/NanumSquareNeo/LICENSE)의 Regular·Bold·ExtraBold, 라틴 문자와 숫자에 시스템 산세리프를 쓴다. **설정 → 화면 → 편집기 폰트**에서 서체와 크기를 바꾸면 본문과 제목에만 반영된다. 코드는 고정폭 글꼴을 유지한다. 로고 글자를 본문에 반복하지 않는다.
