# macOS 앱 릴리스

[GitHub Releases](https://github.com/opqrapp/r6/releases)에서 **Desktop release** 작업이 성공한 버전의 `.pkg` 설치 프로그램을 받습니다. Apple Silicon과 macOS 15 이상을 지원합니다. 앱과 패키지는 각각 Developer ID로 서명하고 [Apple의 공증](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)을 받습니다. ZIP은 Sparkle 업데이트에 사용합니다.

| 앱 | GitHub 태그 예시 | 릴리스 종류 | 기본 동기화 서버 | 업데이트 피드 |
| --- | --- | --- | --- | --- |
| r6 Beta | `desktop-v0.1.4-beta.1` | Pre-release | `https://r6-beta.exe.xyz` | [beta](https://opqrapp.github.io/r6/beta/appcast.xml) |
| r6 | `desktop-v0.1.4` | 정식 | `https://r6-prod.exe.xyz` | [prod](https://opqrapp.github.io/r6/prod/appcast.xml) |

## 설치와 업데이트

1. 같은 채널의 앱을 종료합니다. 내려받은 `.pkg`를 열고 안내에 따라 설치합니다. 베타는 `/Applications/r6 Beta.app`, 정식은 `/Applications/r6.app`에 설치됩니다. 다른 폴더에 있는 복사본은 바뀌지 않습니다.
2. 베타와 정식은 함께 설치할 수 있습니다. [앱별 저장 공간](sync-environments.md#앱별-저장-공간)과 로그인 정보를 따로 사용합니다. 외부 `.r6`를 열면 베타는 전용 사본에서 편집하고 정식은 원본에서 편집합니다. 기본 문서 처리자로 등록하는 앱은 정식뿐입니다. macOS의 기존 연결은 Finder의 **정보 가져오기 → 다음으로 열기**에서 확인할 수 있습니다.
3. 앱은 하루 간격으로 자기 채널의 업데이트를 확인합니다. **앱 메뉴 → 업데이트 확인…**으로 직접 확인할 수도 있습니다. 새 버전이 있으면 변경 내역을 보고 설치·재시작을 선택합니다. **업데이트 자동 설치**는 처음에는 꺼져 있습니다. 작업 중 가져오기나 저장 오류로 종료가 취소되면 문제를 해결하고 다시 시도하세요.

## 발행

[릴리스 버전 규칙](../AGENTS.md#릴리스-버전)에 따라 데스크톱의 최신 정식 버전에서 기본적으로 패치를 1 올립니다. 메이저나 마이너는 사용자가 명시적으로 요청할 때만 올립니다. 예를 들어 `desktop-v0.1.3` 다음 베타는 `desktop-v0.1.4-beta.1`이고, 검증 후 정식 버전은 `desktop-v0.1.4`입니다. 서버 버전은 따로 관리합니다.

1. 배포할 변경을 `main`에 병합하고 커밋을 정합니다. [새 릴리스](https://github.com/opqrapp/r6/releases/new)에서 해당 커밋에 `desktop-v0.1.4-beta.1` 같은 태그를 만들고, 변경 내역을 적고 **Set as a pre-release**를 선택해 발행합니다. 태그 푸시와 초안 저장만으로는 배포되지 않습니다. 서버용 `server-v*` 태그는 별도로 유지합니다.
2. [Desktop release](../.github/workflows/desktop-release.yml)가 성공하면 베타 PKG를 설치하고 처음 실행할 때 차단 경고가 없는지 확인합니다. 다음 베타는 `desktop-v0.1.4-beta.2`처럼 번호를 올립니다. 기존 베타에서 업데이트를 확인하고 업데이트 적용 후 문서 저장, 재시작, 키체인 로그인 유지와 동기화를 점검합니다.
3. 정식은 같은 버전의 베타 배포가 성공한 **같은 커밋**에 새 태그 `desktop-v0.1.4`을 만들고 프리릴리스 표시를 끄고 발행합니다. 그동안 `main`이 진행됐다면 베타 커밋을 직접 지정합니다. 베타 릴리스를 편집해 정식으로 바꾸지 않습니다.

[워크플로](../.github/workflows/desktop-release.yml)는 릴리스 태그와 `main` 이력, 베타 성공 여부를 검사하고 macOS에서 테스트한 뒤 채널별로 다시 빌드합니다. 표시 버전은 태그의 세 숫자, 로컬 미리보기는 빌드 1을 사용하고 발행본의 빌드 번호는 `github.run_number + 1`입니다. 한 채널에서는 버전과 빌드 번호가 모두 증가해야 합니다. 베타 순번은 PKG·ZIP 파일명과 업데이트 안내에 표시합니다.

[배포 스크립트](../script/desktop/publish.py)는 ZIP, PKG, SHA256SUMS, 서명된 appcast.xml을 순서대로 릴리스에 첨부하고 공개 주소에서 다시 받아 원본과 대조합니다. 동일한 파일은 Actions 아티팩트에도 남습니다. Pages 사이트는 한 번에 교체되므로 다른 채널의 최신 피드를 함께 게시합니다. 처음 발행하기 전에는 해당 채널의 피드가 없습니다.

베타와 정식은 같은 커밋에서 서로 다른 피드를 만듭니다. [같은 커밋으로 릴리스를 발행할 때 이전 피드가 남는 문제](https://github.com/actions/deploy-pages/issues/383)를 피하기 위해 릴리스 작업은 두 XML의 SHA-256을 [Publish desktop feeds](../.github/workflows/desktop-feeds.yml)에 넘기고 완료를 기다립니다. 이 작업은 `main`에서 `workflow_dispatch`로 실행되며 최신 피드를 대조한 뒤 공식 Pages 액션으로 게시합니다. [공개 주소 검사](../script/desktop/pages.py)는 두 주소에서 내려받은 XML이 모두 원본과 일치할 때 통과합니다. 404나 이전 버전이 반환되면 최대 12분간 조회만 반복합니다.

## 한 번 설정할 항목

- [GitHub Pages](https://github.com/opqrapp/r6/settings/pages)의 배포 소스를 **GitHub Actions**로 설정합니다. `github-pages` 환경에서 `desktop-v*` 태그 배포를 허용합니다. 사이트 주소는 `https://opqrapp.github.io/r6/`입니다.
- [GitHub Environments](https://github.com/opqrapp/r6/settings/environments)에서 `desktop-beta`와 `desktop-prod`의 배포 대상을 각각 `desktop-v*.*.*-beta.*`, `desktop-v*.*.*` **태그**로 제한합니다. 정확한 형식과 프리릴리스 여부는 [verify.py](../script/desktop/verify.py)가 검사합니다. 배포 권한이 있는 사람만 태그를 만들도록 관리합니다.
- 각 앱 환경에 변수 `SPARKLE_PUBLIC_KEY`와 비밀값 `SPARKLE_PRIVATE_KEY`를 등록합니다. 서버 토큰은 사용하지 않습니다. 각 키는 [Sparkle](https://sparkle-project.org/documentation/)의 `generate_keys`로 만든 쌍입니다. 이 Mac의 키체인 계정은 각각 `com.opqrapp.r6.beta`, `com.opqrapp.r6.prod`입니다. [키 관리 도구](../script/desktop/sparkle.sh)를 준비한 후 아래 명령으로 공개키만 확인할 수 있습니다.

```sh
./script/desktop/sparkle.sh
.build/sparkle/bin/generate_keys --account com.opqrapp.r6.beta -p
.build/sparkle/bin/generate_keys --account com.opqrapp.r6.prod -p
```

**개인키를 별도로 안전하게 백업하세요.** 서명된 피드와 ZIP이 모두 필요합니다. 이 설정에서는 키를 잃어버리거나 새 키로 바꾸면 기존 앱은 다음 업데이트를 받지 못하고 새 앱을 수동 설치해야 합니다. 개인키를 코드, 로그, ZIP에 포함하지 마세요.

### Apple 서명과 공증

`desktop-beta`와 `desktop-prod`에 각각 다음 항목을 등록합니다. GitHub의 [환경별 배포 보호](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)를 적용하세요. 정식 태그 패턴에는 베타도 일치하므로 태그 관리 권한을 제한하고 워크플로 변경을 검토합니다.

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
2. [서명 스크립트](../script/desktop/sign_apple.sh)는 Sparkle 내부 실행 파일부터 앱 본체까지 Hardened Runtime과 타임스탬프를 적용합니다. 임시 ZIP을 제출해 승인되면 앱에 티켓을 첨부합니다. 이 앱으로 채널별 PKG를 만들고 서명, 공증과 티켓 첨부를 반복합니다.
3. [패키징](../script/desktop/package.py) 단계에서 앱을 최종 ZIP으로 묶고 다시 풀어 서명과 공증 티켓, Gatekeeper를 검사합니다. Sparkle은 ZIP과 피드만 서명합니다. PKG와 ZIP의 SHA-256을 각각 계산합니다.
4. 공증이 거절되거나 대기 시간이 초과되면 파일 게시를 중단합니다. 로그의 제출 ID로 `xcrun notarytool info` 또는 `log`를 조회하세요. 시간 초과 후에도 Apple의 심사가 계속될 수 있습니다. 재배포는 [배포 승인 규칙](../AGENTS.md)에 따릅니다.

## 실패 시 복구와 로컬 검사

- 재실행과 피드 복구에는 [배포 승인 절차](../AGENTS.md#배포-전-사용자-승인)를 따릅니다. 검증이나 빌드가 실패하면 원인을 확인하고 **Re-run all jobs**를 선택합니다. 파일 업로드 도중 실패했다면 해당 실행의 **publish** 작업부터 다시 실행해 같은 아티팩트를 사용합니다. 이미 첨부한 파일과 다르면 새 버전으로 배포합니다.
- 릴리스 파일은 정상인데 공개 피드만 누락되거나 오래됐다면 정식과 베타 각각의 최신 릴리스에서 검증한 `appcast.xml`의 SHA-256을 준비합니다. 승인한 커밋이 원격 `main`인지 확인하고 [Publish desktop feeds](../.github/workflows/desktop-feeds.yml)를 `main`에서 실행합니다. `prod_sha256`과 `beta_sha256`에는 접두사 없이 소문자 16진수 64자만 입력합니다. 두 채널의 최신 피드가 지정한 값과 일치할 때만 기존 서명 파일을 그대로 함께 게시합니다. 앱 재빌드와 릴리스 수정은 없습니다.
- 현재 방식은 발행 후 파일을 첨부합니다. [릴리스 변경 불가 설정](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)을 켜려면 먼저 초안에서 파일을 준비한 뒤 발행하는 방식으로 전환해야 합니다.
- 릴리스 빌드 중간 산출물은 `dist/release/*.staged`에 둡니다. 서명 전에는 `.app`으로 이름을 바꿔도 실행할 수 없습니다.
- 저장소 루트에서 아래 순서로 실행합니다. Python 3.11 이상을 사용합니다. 마지막 검사는 임시 폴더에서 일회용 키로 두 채널을 실제 빌드하고 업데이트 서명, 압축 해제, 앱 구조와 잘못된 캐시 거부를 확인합니다. Apple 인증이나 서버 배포는 실행하지 않습니다. 단위 검사에서는 임시 앱으로 PKG 구성과 실패 처리를 검증하고, 빌드 검사에서는 Apple 공증을 대역으로 교체합니다.

```sh
./script/test.sh --no-motion
python3 -m unittest discover -s Tests/DesktopRelease
Tests/DesktopRelease/build.sh
```
