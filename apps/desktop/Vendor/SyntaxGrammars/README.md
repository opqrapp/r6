# 코드 문법 출처

[SwiftHighlight 1.0.0](https://github.com/CreatureSurvive/SwiftHighlight/releases/tag/1.0.0)의 언어 정의와 패턴 해석 방식을 [MIT 라이선스](LICENSE)에 따라 Blood로 옮겼습니다. 기준 커밋은 `6e405acc136ab9ee0f6584d28d73cb62a30ee246`입니다.

[편집기](../../BloodUI/Editor/)의 `grammar_*.blood`에서 언어별 규칙을 편집합니다. `grammar_native.blood`에는 프로젝트의 Blood 문법도 포함합니다. `syntax_*.blood`는 패턴 해석, 줄별 상태와 UTF-16 색상 범위를 처리합니다. 빌드할 때 원본 프로젝트를 내려받거나 Swift 모듈을 링크할 필요가 없습니다.
