# macOS 앱 릴리스

[GitHub Releases](https://github.com/opqrapp/r6/releases)에서 **Desktop release** 작업이 성공한 버전의 ZIP을 받습니다. Apple Silicon과 macOS 15 이상을 지원합니다. 현재 빌드는 ad-hoc 서명을 사용하며 [Apple Developer ID 서명과 공증](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)을 아직 적용하지 않았습니다. 인터넷에서 받은 앱을 macOS가 처음 열 때 차단할 수 있습니다.

| 앱 | GitHub 태그 예시 | 릴리스 종류 | 기본 동기화 서버 | 업데이트 피드 |
| --- | --- | --- | --- | --- |
| r6 Beta | `desktop-v0.1.4-beta.1` | Pre-release | `https://r6-beta.exe.xyz` | [beta](https://opqrapp.github.io/r6/beta/appcast.xml) |
| r6 | `desktop-v0.1.4` | 정식 | `https://r6-prod.exe.xyz` | [prod](https://opqrapp.github.io/r6/prod/appcast.xml) |

## 설치와 업데이트

1. 처음에는 ZIP을 풀고 앱을 응용 프로그램 폴더로 옮깁니다. 업데이트 기능이 없는 기존 개발 빌드를 쓰고 있다면 같은 채널의 창을 모두 닫은 뒤 설치합니다.
2. 베타와 정식은 함께 설치할 수 있습니다. 각각 기본 워크스페이스, 설정, 키체인 항목을 따로 사용합니다. 같은 로컬 파일을 직접 열면 원본에 저장하므로 베타에서는 사본으로 시험하세요. 새 워크스페이스는 [동기화 설정](sync-environments.md)에서 인증하고 연결할 때까지 로컬에만 저장됩니다.
3. 앱은 하루 간격으로 자기 채널의 업데이트를 확인합니다. **앱 메뉴 → 업데이트 확인…**으로 직접 확인할 수도 있습니다. 새 버전이 있으면 변경 내역을 보고 설치·재시작을 선택합니다. **업데이트 자동 설치**는 처음에는 꺼져 있습니다. 작업 중 가져오기나 저장 오류로 종료가 취소되면 문제를 해결하고 다시 시도하세요.

## 발행

[릴리스 버전 규칙](../AGENTS.md#릴리스-버전)에 따라 데스크톱의 최신 정식 버전에서 기본적으로 패치를 1 올립니다. 메이저나 마이너는 사용자가 명시적으로 요청할 때만 올립니다. 예를 들어 `desktop-v0.1.3` 다음 베타는 `desktop-v0.1.4-beta.1`이고, 검증 후 정식 버전은 `desktop-v0.1.4`입니다. 서버 버전은 따로 관리합니다.

1. 배포할 변경을 `main`에 병합하고 커밋을 정합니다. [새 릴리스](https://github.com/opqrapp/r6/releases/new)에서 해당 커밋에 `desktop-v0.1.4-beta.1` 같은 태그를 만들고, 변경 내역을 적고 **Set as a pre-release**를 선택해 발행합니다. 태그 푸시와 초안 저장만으로는 배포되지 않습니다. 서버용 `server-v*` 태그는 별도로 유지합니다.
2. [Desktop release](../.github/workflows/desktop-release.yml)가 성공하면 ZIP을 설치합니다. 다음 베타는 `desktop-v0.1.4-beta.2`처럼 번호를 올립니다. 기존 베타에서 업데이트를 확인하고 문서 저장, 재시작, 동기화를 점검합니다.
3. 정식은 같은 버전의 베타 배포가 성공한 **같은 커밋**에 새 태그 `desktop-v0.1.4`을 만들고 프리릴리스 표시를 끄고 발행합니다. 그동안 `main`이 진행됐다면 베타 커밋을 직접 지정합니다. 베타 릴리스를 편집해 정식으로 바꾸지 않습니다.

[워크플로](../.github/workflows/desktop-release.yml)는 릴리스 태그와 `main` 이력, 베타 성공 여부를 검사하고 macOS에서 테스트한 뒤 채널별로 다시 빌드합니다. 표시 버전은 태그의 세 숫자, 로컬 미리보기는 빌드 1을 사용하고 발행본의 빌드 번호는 `github.run_number + 1`입니다. 한 채널에서는 버전과 빌드 번호가 모두 증가해야 합니다. 베타 순번은 ZIP 파일명과 업데이트 안내에 표시합니다.

[배포 스크립트](../script/desktop/publish.py)는 ZIP, SHA256SUMS, 서명된 appcast.xml을 순서대로 릴리스에 첨부하고 공개 주소에서 다시 받아 원본과 대조합니다. 동일한 파일은 Actions 아티팩트에도 남습니다. Pages 사이트는 한 번에 교체되므로 다른 채널의 최신 피드를 함께 게시합니다. 처음 발행하기 전에는 해당 채널의 피드가 없습니다.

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

## 실패 시 복구와 로컬 검사

- 검증이나 빌드 단계에서 실패하면 원인을 확인하고 **Re-run all jobs**를 선택합니다. 공개 단계부터는 기존 파일을 덮어쓰지 않습니다. 업로드나 Pages 게시에 실패했다면 해당 실행의 **publish** 작업부터 다시 실행해 같은 아티팩트를 사용합니다. 이미 첨부한 파일과 다르면 새 버전으로 배포합니다.
- 현재 방식은 발행 후 파일을 첨부합니다. [릴리스 변경 불가 설정](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)을 켜려면 먼저 초안에서 파일을 준비한 뒤 발행하는 방식으로 전환해야 합니다.
- 저장소 루트에서 아래 순서로 실행합니다. Python 3.11 이상을 사용합니다. 마지막 검사는 임시 폴더에서 일회용 키로 두 채널을 실제 빌드하고 업데이트 서명, 압축 해제, 앱 구조와 잘못된 캐시 거부를 확인합니다. 운영 키나 서버 접속은 필요하지 않습니다.

```sh
./script/test.sh --no-motion
python3 -m unittest discover -s Tests/DesktopRelease
Tests/DesktopRelease/build.sh
```
