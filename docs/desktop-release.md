# 닷빔 macOS 앱 릴리스

[GitHub Releases](https://github.com/opqrapp/r6/releases)에서 **Desktop release** 작업이 성공한 버전의 `.pkg` 설치 프로그램을 받습니다. Apple Silicon과 macOS 15 이상을 지원합니다. 앱과 패키지는 각각 Developer ID로 서명하고 [Apple의 공증](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)을 받습니다. ZIP은 Sparkle 업데이트에 사용합니다.

## 설치와 업데이트

1. 닷빔과 이전 버전의 앱을 모두 종료하고 `.pkg`를 엽니다. **정식과 베타 모두 `/Applications/dotbeam.app`에 설치됩니다.** 번들 ID는 기존 정식 앱과 같은 `com.opqrapp.r6.prod`입니다. 베타를 직접 설치해도 기존 업데이트 구독과 서버 선택을 유지합니다. 새로 설치했다면 기본값은 **정식만**, **운영 서버**입니다.
2. **설정 → 앱 → 업데이트 및 서버**에서 현재 버전과 빌드 번호를 확인합니다. **베타 버전 포함**을 켜면 정식과 베타 중 더 높은 빌드를 받습니다. 로그인과 동기화 서버는 유지됩니다. 베타에서도 외부 `.r6` 원본을 편집하므로 중요한 파일은 미리 백업하세요.
3. 자동 확인을 허용한 앱은 시작할 때 바로 확인하고 이후 1분마다 새 버전을 확인합니다. 이미 확인하거나 설치를 진행 중일 때는 중복 요청하지 않습니다. **업데이트 확인**으로 직접 확인할 수도 있습니다. 구독에 맞는 더 높은 빌드가 있으면 각 작업 창 하단 상태바의 저장 아이콘 왼쪽에 **업데이트**가 표시됩니다. 같은 빌드가 정식으로 승격되면 다시 설치하지 않습니다.
4. **업데이트**를 눌러 채널과 빌드를 확인한 뒤 **다운로드**를 선택합니다. 팝오버를 **닫기**나 Esc로 닫아도 진행률은 상태바에 남습니다. 전송을 중단하려면 **다운로드 취소**를 누르세요. 준비가 끝나면 **재시작 대기 → 재시작하여 설치**를 선택합니다. 저장이나 입력이 끝나지 않아 종료가 보류되면 문제를 해결한 뒤 다시 시도하세요.
5. **자동 설치**는 처음에 꺼져 있습니다. 켜면 백그라운드에서 받는 동안 진행률과 취소 버튼 없이 **다운로드 중**이 표시되고, 준비된 업데이트는 앱을 종료할 때 설치될 수 있습니다. **베타 버전 포함**을 끄려면 대기 중인 베타를 먼저 설치하거나 **업데이트 및 서버**에서 단계에 따라 **이 버전 건너뛰기** 또는 **설치 취소**를 선택하세요.
6. 서버 전환은 선택한 서버의 작업공간만 엽니다. [로그인과 서버 전환 안내](../apps/desktop/README.md#베타-업데이트와-서버-선택)를 참고하세요.

## 기존 정식 앱에서 전환하기

설치 프로그램은 `/Applications`에 있는 `Spacer.app`, `PadoPado.app`, `파도파도.app`, `r6.app`을 삭제하지 않습니다. 이 앱들은 `dotbeam.app`과 같은 계정·설정·작업 폴더를 쓰므로 함께 실행하지 마세요. 닷빔에서 문서와 로그인 상태를 확인하고 Dock의 바로가기가 이전 앱을 가리키면 교체하세요. 기존 `.r6` 파일과 문서 링크는 그대로 사용합니다.

## 기존 베타 앱에서 전환하기

이전 `/Applications/r6 Beta.app`은 설치 프로그램의 교체 대상에서 제외됩니다. 기존 앱과 `~/Library/Application Support/com.opqrapp.r6.beta/` 아래의 로컬 사본, 미전송 자료, 키체인 항목을 그대로 두세요. 통합 앱은 이 폴더를 자동으로 가져오거나 병합하지 않습니다.

- **서버에 동기화한 노트**는 통합 앱에서 **베타 서버**를 선택하고 같은 Google 계정으로 로그인하면 새 사본으로 열 수 있습니다.
- **기존 앱에만 남은 변경**은 기존 앱에서 동기화를 마친 뒤 통합 앱에서 확인하세요. 동기화가 막혔다면 기존 자료를 보존하고 먼저 충돌을 확인하세요.
- **전용 개요 사본**은 기존 앱에서 새 이름으로 외부에 저장한 뒤 통합 앱으로 엽니다. 기존 `r6-beta://` 링크는 통합 앱의 **파일 → 문서 링크 열기…**에도 붙여넣을 수 있습니다.

## 발행

[릴리스 버전 규칙](../AGENTS.md#릴리스-버전)에 따라 데스크톱의 최신 정식 버전에서 기본적으로 패치를 1 올립니다. 메이저나 마이너는 사용자가 명시적으로 요청할 때만 올립니다. 예를 들어 `desktop-v0.1.3` 다음 베타는 `desktop-v0.1.4-beta.1`이고, 검증 후 정식 버전은 `desktop-v0.1.4`입니다. 서버 버전은 따로 관리합니다.

### 배포 전 검증과 승인

1. 베타는 변경을 로컬 `main`에 병합한 뒤 배포할 커밋을 정합니다. 정식은 검증한 최신 베타의 커밋을 사용합니다.
2. 맥앱 배포 요청에는 [`uidone`의 로컬 UI 검증](../AGENTS.md#맥앱-배포-전-로컬-검증)이 포함됩니다. [검사 명령](../README.md#검증)을 실행하면 로컬 Mac에서 창이 열리고 포커스가 잠시 바뀔 수 있습니다. UI 검증용 VM은 사용하지 않습니다. 이번 요청에서 검증한 Git 트리와 배포할 커밋의 트리가 같으면 결과를 재사용합니다. 내용이 바뀌면 다시 검증합니다.
3. 검증을 통과한 뒤 환경, SHA, 태그, 실행할 작업과 영향을 알리고 [배포 승인을 별도로 받습니다](../AGENTS.md#배포-전-사용자-승인). 서버 베타 자동 배포를 유발하는 `main` 푸시에도 승인이 필요합니다. 정식 발행과 실패 후 재시도는 각각 새 승인을 받습니다.
4. 승인 후 [배포용 Tart VM 절차](../AGENTS.md#맥앱-배포용-로컬-tart-vm)에 따라 `r6-tart-actions start`로 일회용 러너를 시작합니다. 발행 직전에 `r6-tart-actions status`에서 `r6-tart-m5`가 온라인·유휴 상태이고 `R6_DESKTOP_RUNNER=tart`인지 확인합니다.

### 베타 발행과 정식 전환

1. [새 릴리스](https://github.com/opqrapp/r6/releases/new)에서 검증하고 승인받은 커밋에 `desktop-v0.1.4-beta.1` 같은 태그를 만들고, 변경 내역을 적고 **Set as a pre-release**를 선택해 발행합니다. 태그 푸시와 초안 저장만으로는 배포되지 않습니다. 서버용 `server-v*` 태그는 별도로 유지합니다.
2. [Desktop release](../.github/workflows/desktop-release.yml)가 성공하면 격리한 검증용 Mac에서 설치 및 업데이트를 확인합니다. 첫 통합 베타는 이전 정식 앱에 구독 선택이 없으므로 PKG로 설치합니다. 다음 베타는 `desktop-v0.1.4-beta.2`처럼 번호를 올립니다. 정식만 선택한 앱에는 베타가 표시되지 않고 베타 구독자만 설치할 수 있는지 확인합니다. 앱 전환 후 문서 저장, 키체인 로그인 유지와 동기화를 점검합니다.
3. 정식은 검증한 **최신 베타와 같은 커밋**에 새 태그 `desktop-v0.1.4`을 만들고 프리릴리스 표시를 끄고 발행합니다. 그동안 `main`이 진행됐다면 베타 커밋을 직접 지정합니다. 베타 릴리스를 편집해 정식으로 바꾸지 않습니다.

### 빌드와 정식 승격

[Desktop release](../.github/workflows/desktop-release.yml)의 `build` 작업은 두 채널 모두 보호된 macOS 러너에서 실행합니다. `build`가 `r6-tart-m5`에 배정됐는지 확인하고 피드 게시까지 추적합니다. 성공·실패·취소와 VM 시작 실패 시에도 [러너 종료와 설정 복원](../AGENTS.md#맥앱-배포용-로컬-tart-vm)을 확인합니다.

앱은 새 베타를 만들 때 한 번만 빌드합니다. GitHub Actions의 베타 빌드에서는 한시적으로 실제 UI 시뮬레이션을 생략합니다. `./script/test.sh --no-ui`로 구조 검사와 UI가 필요 없는 테스트를 실행하고 검사 프로그램을 컴파일합니다. 검사 프로그램은 실행 최적화를 생략하고 컴파일과 링크를 마칩니다. 프로덕션 앱은 기존 최적화 설정으로 동시에 빌드합니다. 두 작업이 모두 성공해야 서명과 공증을 시작합니다.

| 단계 | 베타 발행 | 정식 승격 |
| --- | --- | --- |
| 앱 | 프로덕션 아이콘으로 빌드하고 앱과 PKG를 Apple 서명·공증 | 베타의 ZIP·PKG를 내려받아 내용 그대로 사용 |
| 버전 표시 예시 | `0.1.4 (빌드 101)` | `0.1.4 (빌드 101)` |
| GitHub 태그 예시 | `desktop-v0.1.4-beta.2` | `desktop-v0.1.4` |
| 업데이트 | 베타 구독자에게만 공개 | 같은 빌드를 두 구독에 공개 |

`CFBundleShortVersionString`과 `R6ReleaseVersion`에는 세 숫자만 넣습니다. `CFBundleVersion`은 베타를 발행한 워크플로의 `run_number + 1`입니다. 새 베타는 직전 정식과 베타보다 빌드 번호가 커야 합니다. 정식 발행 후에는 같은 버전의 베타를 더 올릴 수 없습니다.

[검증 단계](../script/desktop/verify.py)에서 태그, `main` 이력과 같은 커밋·버전의 마지막 베타 실행 성공 여부를 확인합니다. 승격할 때는 베타의 서명된 `preview.xml`과 ZIP 서명, `SHA256SUMS.sig`로 서명한 두 파일의 체크섬을 대조합니다. 정식 파일명에서 베타 접미사를 빼고 새 이름에 맞춰 체크섬 목록을 씁니다. 정식 릴리스 노트와 주소를 담은 피드를 새로 서명합니다. ZIP과 PKG의 SHA-256은 각각 베타와 일치해야 합니다.

이 절차가 적용되기 전의 베타에는 체크섬 서명이 없습니다. 처음 전환할 때는 새 워크플로를 포함한 커밋에 다음 베타 순번을 붙여 발행하고 검증하세요. 원본이나 서명이 없거나 다르면 승격을 중단합니다.

### 업데이트 피드

앱이 확인하는 시점에 GitHub Pages에서 새 피드를 제공해야 알림이 표시됩니다. 게시나 캐시 갱신이 늦어지면 다음 확인 때까지 기다려야 합니다.

[개발 앱의 베타 업데이트 테스트](../README.md#개발-앱에서-베타-업데이트-시험하기)는 피드와 ZIP의 서명을 확인하고 최대 128MiB까지 내려받습니다. **재시작하여 설치**를 누르면 압축 해제와 설치를 건너뛰고 현재 개발 앱만 재실행합니다. 배포 서명 키를 교체할 때는 [개발 앱의 공개키](../apps/desktop/BloodUI/Services/update_signature.blood)와 [서명 검사 표본](../Tests/DesktopUpdates/Fixtures/)도 함께 갱신하세요.

| 대상 | Pages 주소 | GitHub Release의 서명 원본 |
| --- | --- | --- |
| 정식만 | [prod](https://opqrapp.github.io/r6/prod/appcast.xml) | 최신 정식의 `appcast.xml` |
| 베타 포함 | [preview](https://opqrapp.github.io/r6/preview/appcast.xml) | 최신 정식보다 높은 베타가 있으면 그 베타의 `preview.xml`, 그 외에는 정식과 동일 |
| 기존 r6 Beta.app | [beta](https://opqrapp.github.io/r6/beta/appcast.xml) | 이전 전용 앱의 마지막 `appcast.xml` 유지 |

[패키징](../script/desktop/package.py) 단계에서 직전 정식 피드의 서명이 현재 키와 일치하는지 검증합니다. 새 베타 항목은 `sparkle:channel`을 `beta`로 지정합니다. [업데이터](../apps/desktop/BloodUI/Services/update_session.blood)는 구독할 때만 이 채널을 허용하고 preview 주소를 사용합니다. 정식은 기본 채널입니다. 기존 앱의 피드 주소와 서명 키는 유지합니다.

[Desktop release](../.github/workflows/desktop-release.yml)의 `publish`는 파일을 올리기 전에 [Publish desktop release](../.github/workflows/desktop-publish.yml)를 `main`에서 한 번 요청하고 결과를 기다립니다. 릴리스 이벤트에서 같은 커밋의 [이전 피드가 남는 문제](https://github.com/actions/deploy-pages/issues/383)를 피하기 위한 절차입니다. 게시 러너가 원래 릴리스와 실행 회차, 성공한 빌드의 아티팩트, 태그와 커밋을 대조합니다. 이 워크플로를 먼저 원격 `main`에 반영해야 합니다.

[게시 스크립트](../script/desktop/publish.py)는 ZIP, PKG, SHA256SUMS, 베타의 SHA256SUMS.sig를 병렬로 첨부하고 공개 주소에서 다시 받아 대조합니다. 모두 일치하면 같은 러너에서 서명한 XML을 마지막으로 첨부하고 세 피드를 Pages에 게시합니다. 각 피드의 공개 내용이 준비한 원본과 일치해야 성공합니다. 재시도할 때는 승인 후 부모의 `publish`부터 다시 실행합니다. 수동 복구와 자동 게시는 같은 대기열을 사용합니다.

피드 게시 목표는 **10초**입니다. Publish desktop release 요약에서 XML 업로드 시작부터 세 공개 주소의 검증 완료까지 확인합니다. 이 구간에는 새 러너 배정이 없습니다. 앞선 게시 러너 대기와 ZIP·PKG 업로드는 제외합니다. 10초를 넘기면 경고를 표시합니다. [공개 주소 검사](../script/desktop/pages.py)는 최대 12분간 조회합니다.

승격 전에 검증할 빌드로 운영·베타 서버에 각각 연결해 확인하세요. 정식 승격 후에는 이전 정식에서 새 업데이트가 보이고 같은 빌드를 설치한 베타에서는 중복 업데이트가 표시되지 않는지 확인하세요. 운영 서버에서는 정식 앱도 읽고 쓸 수 있는 형식으로 동기화해야 합니다. 서버 기능이 필요한 변경은 클라이언트와 서버 간 지원 여부를 확인하세요. 서버 배포는 [별도 절차](sync-environments.md#배포와-검증)를 따릅니다.

## 한 번 설정할 항목

- [GitHub Pages](https://github.com/opqrapp/r6/settings/pages)의 배포 소스를 **GitHub Actions**로 설정합니다. `github-pages` 환경에서 피드 워크플로가 실행되는 `main` 브랜치를 허용합니다. 사이트 주소는 `https://opqrapp.github.io/r6/`입니다.
- [GitHub Environments](https://github.com/opqrapp/r6/settings/environments)에서 `desktop-beta`와 `desktop-prod`의 배포 대상을 각각 `desktop-v*.*.*-beta.*`, `desktop-v*.*.*` **태그**로 제한합니다. 정확한 형식과 프리릴리스 여부는 [verify.py](../script/desktop/verify.py)가 검사합니다. 배포 권한이 있는 사람만 태그를 만들도록 관리합니다.
- 베타 발행은 먼저 `desktop-beta`의 보호 규칙을 확인합니다. 두 채널의 피드는 기존 `desktop-prod` 환경에서 서명합니다. Apple 인증 정보는 베타를 만들 때만 사용합니다. 이 환경에서 두 종류의 태그를 허용하는지 확인하세요. `desktop-beta`의 이전 전용 키는 통합 앱에 사용하지 않습니다.
- `desktop-prod`에서 기존 `SPARKLE_PUBLIC_KEY` 변수와 `SPARKLE_PRIVATE_KEY` 비밀값을 유지하세요. [Sparkle 도구](../script/desktop/sparkle.sh)를 준비한 후 아래 명령으로 공개키를 확인할 수 있습니다.

```sh
./script/desktop/sparkle.sh
.build/sparkle/bin/generate_keys --account com.opqrapp.r6.prod -p
```

**개인키를 별도로 안전하게 백업하세요.** 서명된 피드와 ZIP이 모두 필요합니다. 이 설정에서는 키를 잃어버리거나 새 키로 바꾸면 기존 앱은 다음 업데이트를 받지 못하고 새 앱을 수동 설치해야 합니다. 개인키를 코드, 로그, ZIP에 포함하지 마세요.

### Apple 서명과 공증

`desktop-prod`에 다음 항목을 등록합니다. GitHub의 [환경별 배포 보호](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)를 적용하세요. 정식 태그 패턴에는 베타도 일치하므로 태그 관리 권한을 제한하고 워크플로 변경을 검토합니다.

| 종류 | 이름 | 내용 |
| --- | --- | --- |
| Secret | `APPLE_APPLICATION_P12_BASE64` | Developer ID Application 인증서와 개인키를 담은 P12. Apple Developer ID G2 중간 인증서도 포함 |
| Secret | `APPLE_INSTALLER_P12_BASE64` | Developer ID Installer 인증서와 개인키를 담은 P12 |
| Secret | `APPLE_CERTIFICATE_PASSWORD` | 위 두 P12의 공통 내보내기 암호. 큰따옴표, 역슬래시와 줄바꿈은 제외 |
| Secret | `APPLE_API_KEY_P8_BASE64` | 공증에 사용할 App Store Connect 팀 API 키의 P8 |
| Variable | `APPLE_TEAM_ID` | 인증서의 Apple Developer 팀 ID |
| Variable | `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID` | App Store Connect 팀 키 ID와 발급자 ID |

파일은 줄바꿈 없이 Base64로 인코딩합니다. [인증서](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)와 [팀 키](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api)는 따로 백업하고 저장소나 배포 파일에 넣지 않습니다.

1. [인증 정보 준비](../script/desktop/apple_credentials.py) 단계가 실행기 임시 키체인에 인증서를 가져오고 팀을 검사합니다. 실행기에 Apple G2 중간 인증서가 없으면 공식 파일의 SHA-256을 대조해 추가합니다. Apple 비밀값은 서명 단계에서만 주입하고 종료 시 임시 키체인과 키 파일을 지웁니다.
2. [서명 스크립트](../script/desktop/sign_apple.sh)는 Sparkle 내부 실행 파일부터 앱 본체까지 Hardened Runtime과 타임스탬프를 적용합니다. 임시 ZIP을 제출해 승인되면 앱에 티켓을 첨부합니다. 이 앱으로 PKG를 만들고 서명, 공증과 티켓 첨부를 반복합니다.
3. [패키징](../script/desktop/package.py) 단계에서 앱을 최종 ZIP으로 묶고 다시 풀어 서명과 공증 티켓, Gatekeeper를 검사합니다. Sparkle로 ZIP과 피드를 서명합니다. PKG와 ZIP의 SHA-256을 함께 기록한 `SHA256SUMS`에도 같은 키로 별도 서명을 만듭니다.
4. 공증이 거절되거나 대기 시간이 초과되면 파일 게시를 중단합니다. 로그의 제출 ID로 `xcrun notarytool info` 또는 `log`를 조회하세요. 시간 초과 후에도 Apple의 심사가 계속될 수 있습니다. 재배포는 [배포 승인 규칙](../AGENTS.md)에 따릅니다.

## 실패 시 복구와 로컬 검사

- 재실행과 피드 복구에는 [배포 승인 절차](../AGENTS.md#배포-전-사용자-승인)를 따릅니다. 검증이나 빌드가 실패하면 원인을 확인하고 **Re-run all jobs**를 선택합니다. 파일 업로드 도중 실패했다면 해당 실행의 **publish** 작업부터 다시 실행해 같은 아티팩트를 사용합니다. 이미 첨부한 파일과 다르면 새 버전으로 배포합니다.
- 공개 피드만 복구하려면 [업데이트 피드](#업데이트-피드) 표의 원본 XML을 각각 검증합니다. [Publish desktop feeds](../.github/workflows/desktop-feeds.yml)를 승인한 `main`에서 실행합니다. `prod_sha256`, `preview_sha256`, `beta_sha256`에 소문자 16진수 64자씩 입력합니다. 최신 버전이 정식이면 처음 두 값은 같습니다. 세 값이 모두 일치할 때만 기존 서명 파일을 함께 게시합니다. 앱 재빌드와 릴리스 수정은 없습니다.
- 현재 방식은 발행 후 파일을 첨부합니다. [릴리스 변경 불가 설정](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)을 켜려면 먼저 초안에서 파일을 준비한 뒤 발행하는 방식으로 전환해야 합니다.
- 릴리스 빌드 중간 산출물은 `dist/release/*.staged`에 둡니다. 서명 전에는 `.app`으로 이름을 바꿔도 실행할 수 없습니다.
- [로컬 UI 검증](../README.md#검증)은 저장소 루트에서 진행합니다. 아래 첫 명령은 검사 창을 열 수 있습니다. 릴리스 절차 검사에는 Python 3.11 이상을 사용합니다. 마지막 검사는 임시 폴더에서 앱을 한 번 빌드하고 임시 홈에서 중간 산출물의 실행 차단을 확인합니다. 일회용 키로 두 채널의 피드를 서명하고, 설치 파일과 체크섬 동시 변조 차단, 승격 전후 파일 일치, 앱 구조와 잘못된 캐시 거부를 확인합니다. Apple 인증이나 서버 배포는 실행하지 않습니다. 단위 검사에서는 임시 앱으로 PKG 구성과 실패 처리를 검증하고, 빌드 검사에서는 Apple 공증을 대역으로 교체합니다.

```sh
./script/test.sh --no-motion
python3 -m unittest discover -s Tests/DesktopRelease
Tests/DesktopRelease/build.sh
```
