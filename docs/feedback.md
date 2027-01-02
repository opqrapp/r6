# 닷빔 피드백

계정 왼쪽의 말풍선에서 작성한다. **보내기**를 누르면 닷빔에 로그인한 계정으로 서버에 접수한다. GitHub 계정은 필요 없다. 서버는 접수 직후 [비공개 GitHub 이슈](https://github.com/opqrapp/dotbeam-feedback/issues) 등록을 시작한다. 앱의 `FB-` 접수번호로 이슈를 검색한다. 번호는 서버가 접수했다는 뜻이다. 네트워크 상태에 따라 GitHub에 보이기까지 시간이 걸릴 수 있다.

제목은 `[dev] [오류] macOS · FB-…` 형식이다. 진단 정보를 모두 꺼도 접수한 서버가 환경을 표시한다.

| 제목 앞 표시 | 접수 서버 | 선택한 노트 글자 |
|---|---|---|
| `[dev]` | 워크트리 Dev·Dev Sync 및 원본 dev | 이 Mac에만 보관한다. |
| `[beta]` | 베타 | 베타 서버에 보관하고 이슈에 인증이 필요한 링크를 남긴다. |
| `[prod]` | 운영 | 운영 서버에 보관하고 이슈에 인증이 필요한 링크를 남긴다. |

세 환경 모두 선택한 화면 캡처와 상세 성능 파일을 비공개 저장소에 올린다. 이슈 본문에서 캡처를 보고 PNG 원본과 CSV 파일을 열 수 있다. [가상 데이터로 만든 이슈](https://github.com/opqrapp/dotbeam-feedback/issues/4)에서 표시 예시를 확인할 수 있다.

## 전송 항목

| 항목 | 처음 열 때 | 처리 방식 |
|---|---|---|
| 메시지 | 필수 | 비공개 이슈 본문에 원문을 기록한다. 공백만 보낼 수 없으며 UTF-8로 8,192바이트까지 받는다. |
| 오류·속도·기능 제안·기타 | 미선택 | 고른 유형을 이슈 제목에 쓴다. |
| 진단 정보 | 켜짐 | **항목별 선택**에서 실제 값을 보고 전체 또는 항목별로 뺄 수 있다. 선택한 값만 이슈에 넣는다. |
| 직전 30초 상세 성능 CSV | 꺼짐 | 피드백 창을 열 때 직전 30초의 표본이 충분하면 따로 선택할 수 있다. 선택하면 이슈에 앱 CPU·메모리의 평균과 최고치도 기록한다. |
| 현재 닷빔 창 사진 | 꺼짐 | 선택할 때 피드백 창을 뺀 앱 화면을 그린다. 다른 분할과 탭 이름도 담긴다. PNG 최대 8 MiB다. |
| 활성 노트에서 보이는 글자 | 꺼짐 | 선택할 때 화면에 표시한 줄에서 추출한다. 다른 분할, 접힌 내용, 숨은 링크 주소는 제외한다. UTF-8 최대 64 KiB다. |

진단에는 버전·빌드·채널과 서버 환경, macOS·Mac 기종·칩·메모리, 화면과 창 크기·배율·입력 언어, Mac과 앱의 현재 부하, 편집 환경, 저장·동기화 상태, 활성 노트의 행·단어 수가 포함된다. 베타를 그대로 정식으로 승격하므로 배포 앱은 빌드 번호와 업데이트 구독 설정을 함께 표시한다. 일부만 읽은 노트는 화면 행 수만 표시하며 큰 노트는 단어 수 측정을 건너뛸 수 있다. 계정, 일련번호, 파일 경로, 노트 제목과 서버 오류 원문은 진단에 넣지 않는다.

화면 캡처와 노트 글자는 체크 상자로 첨부하거나 해제한다. 사진은 **크게 보기**를 눌러 확인할 수 있다. 미리보기를 열지 않아도 체크한 사진이 전송된다. 진단 정보를 한꺼번에 켜도 성능 CSV나 화면 캡처가 선택되지 않는다. 창을 닫고 초안을 다시 열면 첨부를 새로 선택해야 한다.

**메시지, 선택한 진단 정보, PNG와 CSV는 비공개 GitHub에 만료 없이 남는다.** 저장소에 읽기 권한이 있는 사람이 볼 수 있다. 파일은 Git 기록에 남으므로 이슈를 닫거나 본문에서 링크를 지워도 삭제되지 않는다. 개인정보나 비밀번호를 포함하지 않도록 주의한다. 별도 선택한 노트 글자는 GitHub에 올리지 않으며 서버 또는 개발용 Mac에서 14일간 보관한다. 캡처에 보이는 노트 글자는 PNG에 포함된다.

### 성능 CSV 읽기

`performance-30s.csv`는 피드백 창을 열기 직전 30초를 5초씩 여섯 구간으로 나눈다. 피드백을 작성하는 동안에는 표본을 갱신하지 않는다. 앱을 실행한 지 30초가 안 됐거나 잠자기 등으로 측정이 끊기면 충분한 표본이 쌓인 뒤 피드백 창을 다시 연다.

| 열 | 의미 |
|---|---|
| `endMs` | 측정 시작부터 해당 구간 끝까지의 밀리초 |
| `cpuPercent` | 코어 하나를 100%로 계산한 앱 CPU 사용률 |
| `footprintBytes`, `residentBytes`, `heapBytes`, `editorBytes` | 앱 메모리 사용량, 상주 메모리, 힙, 편집기 사용량 |
| `sentBytes`, `receivedBytes` | 구간별 송수신 바이트 수 |

앱이 5초마다 수집하는 표본에 피드백 창을 여는 순간의 측정값을 추가한다. 정기 측정과 구간 경계가 다르면 CPU 시간과 송수신량은 겹치는 시간에 비례해 나눠 추정한다. 예를 들어 30초에 정기 측정을 하고 34초에 창을 열면 마지막 구간은 29~34초다. 30~34초의 증가량을 모두 반영한다. 메모리는 구간 끝에 가까운 실제 측정값을 쓰고 마지막 행에는 창을 여는 순간의 값을 쓴다. 절대 시각, 계정, 경로와 문서 내용은 파일에 넣지 않는다.

## 개발용 Mac 연결

이 Mac의 `~/.config/r6/feedback/dev.toml`은 workkit의 암호화된 `r6/dev-feedback` 설정을 가리키는 심볼릭 링크다. 새 Mac에서 처음 연결할 때는 mise의 fnox와 개인 age 키를 준비한 뒤 아래 명령을 실행한다. 기존 링크가 있으면 대상을 먼저 확인한다.

```sh
workkit="$HOME/prjs/personal/workkit"
"$workkit/workkit" env check r6 -e dev-feedback
mkdir -p -m 700 "$HOME/.config/r6/feedback"
ln -s "$workkit/projects/r6/dev-feedback/fnox.toml" "$HOME/.config/r6/feedback/dev.toml"
```

일반 개발 앱에 포함된 서버와 원본의 `./script/server.sh dev run`은 `-dev-feedback`으로 시작한다. 서버가 시작할 때 `~/.local/share/mise/shims/fnox`로 이 프로필만 읽는다. 앱 번들에 키를 넣지 않는다. 설정이나 키를 바꾼 뒤에는 개발 앱 또는 원본 서버를 다시 시작한다. 복호화에 실패하면 새 피드백 요청은 503으로 거절한다. 기존 피드백 상태 조회와 문서 작업은 계속할 수 있다.

과거 `LOCAL-` 접수는 자동 발행 대상에서 제외한다. 단위·통합 검사와 `--verify`에서 시작하는 워크트리 서버는 이 Mac에만 접수하고 개발용 키를 읽지 않는다.

## 실제 발행 준비

1. [피드백 저장소](https://github.com/opqrapp/dotbeam-feedback)가 비공개이고 Issues가 켜져 있는지 확인한다. 서버는 이름과 저장소 ID `1521256285`, 공개 범위와 활성 상태를 매번 확인한다. 저장소를 새로 만들거나 옮기면 자동으로 따라가지 않는다.
2. [조직 기본 권한](https://docs.github.com/en/organizations/managing-user-access-to-your-organizations-repositories/managing-repository-roles/setting-base-permissions-for-an-organization), [조직 설치 앱](https://github.com/organizations/opqrapp/settings/installations)과 [조직 웹훅](https://github.com/organizations/opqrapp/settings/hooks)을 점검한다. 기본 권한이 Read이면 새 조직원도 이슈를 볼 수 있다. 모든 저장소에 접근하는 앱은 기존 연동을 유지하면서 [필요한 저장소만 선택](https://docs.github.com/en/apps/using-github-apps/reviewing-and-modifying-installed-github-apps)한다.
3. [조직에서 GitHub App 등록](https://github.com/organizations/opqrapp/settings/apps/new) 화면에 고유한 이름과 홈페이지를 입력한다. 예를 들어 `opqrapp-dotbeam-feedback`과 `https://github.com/opqrapp/r6`를 쓴다. **Webhook → Active**를 끄고 **Only on this account**를 고른다. **Repository permissions**에서 **Issues**와 **Contents**를 **Read and write**로 설정하고 기본 Metadata 읽기를 유지한다. 기존 앱은 권한 변경을 저장한 뒤 조직의 설치 설정에서도 변경을 승인한다. [등록 절차](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/registering-a-github-app)와 [이슈 생성 권한](https://docs.github.com/en/rest/issues/issues#create-an-issue)을 참고한다.
4. **Install App → opqrapp → Only select repositories**에서 **dotbeam-feedback** 하나만 골라 [설치](https://docs.github.com/en/apps/using-github-apps/installing-your-own-github-app)한다. 앱 설정의 **App ID**와 설치 설정 주소 끝의 숫자인 **Installation ID**를 구분한다. **Generate a private key**로 받은 PEM은 서버의 비밀 저장소에만 옮긴다. 키나 열람용 비밀번호를 채팅·Git·맥앱 번들에 넣지 않는다.

### GitHub Actions와 서버 설정

서버 저장소의 [GitHub Actions 환경](https://github.com/opqrapp/r6/settings/environments)에서 `beta`와 `prod`에 각각 네 가지 Secrets를 등록한다. 베타는 `main` 브랜치, 운영은 `server-v*` 태그로 제한한다. 두 환경은 같은 비공개 피드백 저장소를 사용한다.

| 환경 Secret | workkit 보관 위치와 입력값 |
|---|---|
| `R6_FEEDBACK_GITHUB_APP_ID` | `r6/dev-feedback`의 같은 이름. 양의 정수 |
| `R6_FEEDBACK_GITHUB_INSTALLATION_ID` | `r6/dev-feedback`의 같은 이름. 양의 정수 |
| `R6_FEEDBACK_GITHUB_PRIVATE_KEY` | `r6/dev-feedback`의 `R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE`이 가리키는 파일의 RSA PEM 원문 전체. 임시 경로를 넣지 않는다. |
| `R6_FEEDBACK_REVIEW_TOKEN` | `r6/beta` 또는 `r6/prod`의 같은 이름. 환경별로 다른 소문자 16진수 64자리 |

키를 교체하면 workkit과 두 환경의 Secrets를 함께 갱신한다. workkit과 GitHub 사이에는 자동 동기화가 없다. 새 키로 베타와 운영 양쪽의 발행을 확인한 뒤 이전 키를 폐기한다. 열람용 토큰을 바꾸면 그 환경에 남은 첨부도 새 토큰으로 열어야 한다.

서버 CI의 배포 단계는 빌드 전에 네 값을 별도로 분리한다. 누락이나 형식 오류가 있으면 설치를 중단한다. 배포 도구는 VM의 일회용 인증서로 설정과 PEM을 암호화해서 전송한다. 설치기는 `/etc/r6-feedback.env`를 `root:root` 소유, 권한 `0600`으로 설치하고 아래 값을 전달한다. 서비스가 시작할 때 설정을 읽는다. 직접 실행한 로컬 배포는 VM의 기존 피드백 설정을 유지한다.

| 변수 | 값 |
|---|---|
| `R6_FEEDBACK_GITHUB_APP_ID` | GitHub App ID |
| `R6_FEEDBACK_GITHUB_INSTALLATION_ID` | opqrapp 설치 ID |
| `R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE` | `/etc/r6-feedback-github.pem`. 소유자와 그룹은 `root:r6-sync`, 권한은 `0640` |
| `R6_FEEDBACK_ORIGIN` | 배포 대상에 따라 `https://r6-beta.exe.xyz` 또는 `https://r6-prod.exe.xyz` |
| `R6_FEEDBACK_REVIEW_TOKEN` | 해당 환경의 첨부 열람용 비밀번호 |

CI 설치기는 새 서버가 인증된 `HEAD /internal/status`에 `X-R6-Feedback: ready`를 반환해야 교체를 확정한다. 이 응답은 로컬 키와 설정을 읽고 접수함을 열었다는 뜻이다. 확인에 실패하면 이전 서버와 설정을 복구한다. GitHub의 실제 이슈 생성 권한과 발행 성공 여부는 별도로 시험한다.

서비스는 이 저장소에만 사용할 수 있는 [설치 토큰](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/authenticating-as-a-github-app-installation)을 매번 발급한다. 기본 권한은 이슈 쓰기다. 새 PNG 또는 CSV를 올릴 때만 Contents 쓰기를 추가로 요청한다. GitHub App 설치 토큰은 [GitHub의 기본 이슈 첨부 경로를 지원하지 않으므로](https://github.com/cli/cli/issues/14309) 서버는 [Contents API](https://docs.github.com/en/rest/repos/contents#create-or-update-file-contents)를 이용한다. 설정이 없거나 불완전하면 피드백 접수는 503으로 닫고 워크스페이스 동기화는 계속한다.

## 접수와 복구

- 새 첨부 기능은 서버를 먼저 업데이트한다. 사진은 `photo`와 함께 `githubPhoto: true`를 받은 경우에만 GitHub로 보낸다. 성능 CSV는 `diagnostics.history`와 숫자 표본 여섯 개를 담은 `performance` 문자열이 모두 있어야 생성한다. 이전 앱에서 접수한 사진과 요약 정보는 새 첨부로 전환하지 않는다.
- 파일은 `main`의 `attachments/<환경>/<접수번호>/screenshot.png`와 `performance-30s.csv`에 저장한다. 선택한 파일이 모두 저장된 뒤 이슈를 만든다. 업로드 중 연결이 끊기면 같은 경로에서 원본과 일치하는 파일만 재사용한다. 이미 다른 내용이 있으면 덮어쓰지 않는다.

- 닷빔 세션으로 `POST /v1/feedback`에 요청 UUID, 메시지, 유형, 진단값과 선택한 첨부를 보낸다. 사용자당 시간당 새 접수 5건, 분당 시도 12회, 본문 12 MiB까지 허용한다. 같은 계정과 UUID로 같은 요청을 보내면 이전 접수번호를 돌려주고 다른 요청은 409로 거절한다.
- 응답이 끊기면 `GET /v1/feedback/{id}`로 본인의 접수번호를 확인한다. 베타와 운영의 노트 글자 및 이전 앱의 사진은 `GET /v1/feedback-files/{receipt}/{photo|text}`에서 HTTP Basic 사용자명 `feedback`과 열람용 비밀번호로만 받을 수 있다. 일반 닷빔 로그인이나 링크만으로는 열리지 않는다.
- systemd 서비스는 동기화 백업 경로와 분리한 `/var/lib/r6-feedback/inbox.sqlite`에 먼저 저장한다. 발행 성공 시 대기 중이던 메시지와 진단 내용, PNG와 CSV를 서버 접수함에서 비운다. 접수 조회와 중복 방지에 필요한 사용자 ID, 요청 UUID, 접수번호, 해시, 시각과 처리 상태는 남긴다. 서버 보호 링크는 14일이 지나면 즉시 차단하고 정리 작업이 원문을 지운다. 과거 로컬 전용 접수의 메시지와 진단 내용은 14일 뒤 정리한다.
- GitHub가 명시적으로 거절하거나 비공개 상태를 확인하지 못하면 본문을 보관하고 5분 뒤 다시 시도한다. 생성 여부가 불확실하면 최근 이슈 100건에서 접수번호 표식을 조회만 한다. 로그에 `needs reconciliation`이 계속 나오면 닫힌 이슈도 포함해 담당자가 접수번호를 대조한다. 확인 전에는 재발행하지 않는다.
- 실연동 후 민감한 정보가 없는 시험 메시지로 접수번호와 이슈 한 건을 대조한다. 선택한 PNG와 CSV만 열리고 해제한 진단값과 별도 노트 원문은 이슈에 없는지 확인한다. 서버 보호 링크는 인증 없이 열리지 않아야 한다.
