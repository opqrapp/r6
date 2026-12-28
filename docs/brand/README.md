# 파도파도 (PadoPado)

**아무리 깊이 파도, 접으면 한 줄.**

![파도파도 한글 로고, 영문 로고와 앱 아이콘](padopado.png)

## 앱 이름

macOS 메뉴 막대와 앱 메뉴, 기본 앱 정보 창에는 언어에 관계없이 **파도파도**를 쓴다. 그 밖의 앱 내 제품명은 한국어로 **파도파도**, 영어로 **PadoPado**다.

앱 파일명과 Finder 표시 이름은 **PadoPado**를 쓴다. 개발용 앱은 이름 뒤에 `Dev`나 `Dev Sync`를 붙이고, 별도 워크트리에서는 표시 이름에 폴더명도 덧붙인다.

정식과 베타는 모두 [`/Applications/PadoPado.app`](../desktop-release.md)에 설치한다. 기존 문서와 계정을 계속 쓸 수 있도록 `.r6`, `.r6workspace`, `r6://` 계열 링크, 번들 ID, 저장 위치, 키체인, 실행 파일과 업데이트 주소는 유지한다.

## 심볼과 로고

[심볼](symbol.svg)은 같은 물결 두 줄이다. 한 줄은 한 번 솟아 한 번 내려간다. 두 줄은 ‘파도’의 반복과 개요의 두 행을 나타낸다.

- 3차 베지어 곡선 `M16 48 C56 6 72 90 112 48` 하나를 사용한다. 왼쪽 마루를 중심점 (64, 48) 주위로 180° 돌리면 오른쪽 골과 포개진다. 가운데 세로선에서 같은 거리의 두 점은 곡률의 크기가 같다.
- 같은 경로를 아래로 32만큼 옮겨 두 번째 줄을 만든다. 두 선 모두 굵기는 16이고 끝은 둥글다. 둘을 함께 같은 비율로 확대·축소한다.
- 남색은 `#111D39`, 하늘색은 `#86C4FF`다. 로고의 글자도 벡터로 그려 별도 글꼴이 필요 없다.

| 용도 | 밝은 배경 | 어두운 배경 |
| --- | --- | --- |
| 심볼 | [남색](symbol-navy.svg) | [하늘색](symbol.svg) |
| 한글 로고 | [파도파도](logo-ko-navy.svg) | [파도파도](logo-ko-sky.svg) |
| 영문 로고 | [PadoPado](logo-en-navy.svg) | [PadoPado](logo-en-sky.svg) |
| 한글 글자만 | [남색](wordmark-navy.svg) | [하늘색](wordmark-sky.svg) |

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

[리소스 복사 단계](../../script/swift_sources.sh)에서 빌드에 맞는 아이콘 하나를 `AppIcon.icns`로 넣는다. [개발용 검사](../../Tests/WorktreeDev/run.sh)와 [배포용 검사](../../Tests/DesktopRelease/build.sh)에서 앱 이름과 번들에 복사한 아이콘을 확인한다.

## 편집 화면의 색과 글꼴

[AppBrand.swift](../../apps/desktop/Sources/AppBrand.swift)는 편집 화면에 사용하는 모래와 먹빛 계열의 색을 관리한다.

| 역할 | 밝은 화면 | 어두운 화면 | AppKit 색상 |
| --- | --- | --- | --- |
| 본문·제목 | `#342F30` | `#EEE9DD` | `padoInk` |
| 로그인 바탕·탭 줄 | `#EEE9DD` | `#342F30` | `padoChrome` |
| 편집 면 | `#FFFEFB` | `#242122` | `padoPaper` |
| 탐색기 바탕 | `#F6F3EB` | `#2D2929` | `padoSidebar` |
| 선택한 항목 | `#E7E0D1` | `#534C48` | `padoSelection` |
| 보조 글자·아이콘 | `#6C655E` | `#C6BDB0` | `padoSecondary` |
| 구분선 | `#E3DDD0` | `#554D49` | `padoSeparator` |

- **읽기와 접근성이 우선이다.** macOS의 대비 증가를 켜면 시스템 색상을 사용한다. 포커스, 텍스트 선택, 경고와 협업 표시 등 의미를 가진 색은 유지한다. 사용자가 선택한 야간 집필 테마의 짙은 녹색 편집 면도 유지한다.
- **본문과 메뉴**의 [기본 글꼴](../../apps/desktop/Sources/AppFonts.swift)은 한글에 [나눔스퀘어 네오](../../apps/desktop/Vendor/NanumSquareNeo/LICENSE)의 Regular·Bold·ExtraBold, 라틴 문자와 숫자에 시스템 산세리프를 쓴다. **설정 → 화면 → 편집기 폰트**에서 서체와 크기를 바꾸면 본문과 제목에만 반영된다. 코드는 고정폭 글꼴을 유지한다. 로고 글자를 본문에 반복하지 않는다.
