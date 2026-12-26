# SwiftHighlight 1.0.0

[SwiftHighlight 1.0.0](https://github.com/CreatureSurvive/SwiftHighlight/releases/tag/1.0.0)의 토큰 분석기, 내장 문법, 편집 세션과 [MIT 라이선스](LICENSE)를 원본 그대로 포함합니다. 테마와 렌더러는 r6에서 사용하지 않습니다.

저장소 루트에서 Bash로 다음 명령을 실행하면 고정한 커밋에서 같은 파일을 가져옵니다. 일반 앱 빌드에는 네트워크 연결이 필요하지 않습니다.

```bash
set -euo pipefail
vendor=apps/desktop/Vendor/SwiftHighlight
commit=6e405acc136ab9ee0f6584d28d73cb62a30ee246
upstream=$(mktemp -d)
trap 'rm -rf "$upstream"' EXIT
git clone --quiet --depth 1 --branch 1.0.0 https://github.com/CreatureSurvive/SwiftHighlight.git "$upstream"
[[ $(git -C "$upstream" rev-parse HEAD) == "$commit" ]]
git -C "$upstream" archive "$commit" LICENSE \
  Sources/SwiftHighlight/{Core,Engine,Grammar,Languages,Highlighter.swift,HighlightSession.swift} |
  tar -xf - -C "$vendor"
```

[빌드 함수](../../../../script/swift_sources.sh)는 개발 빌드에서도 SwiftHighlight를 최적화한 정적 라이브러리로 컴파일합니다. 앱 번들의 `Contents/Resources/SwiftHighlight-LICENSE.txt`에 라이선스를 복사합니다.
