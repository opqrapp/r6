# r6 동기화 환경

| 채널 | 번들 ID | 데이터 | 접속 주소 |
| --- | --- | --- | --- |
| 원본 dev | `com.opqrapp.r6.dev` | 로컬 테스트 | `http://127.0.0.1:8787` 또는 직접 지정한 서버 |
| 워크트리 dev | `com.opqrapp.r6.dev.<UUID>` | 워크트리별 로컬 편집 | 연결 불가 |
| 워크트리 dev 동기화 | `com.opqrapp.r6.dev.<UUID>.sync` | 동기화 실험 | 전용 루프백 주소 |
| beta | `com.opqrapp.r6.beta` | 시험 데이터 | `https://r6-beta.exe.xyz` |
| prod | `com.opqrapp.r6.prod` | 개인 실사용 | `https://r6-prod.exe.xyz` |

## 추가 워크트리에서 개발할 때

- 기본 실행과 `--with-sync`는 각각 `~/Library/Application Support/<번들 ID>/Workspaces/`에 독립된 공간을 만듭니다. 워크트리 전용 앱은 해당 폴더에서만 워크스페이스를 열거나 만들 수 있습니다. 기존 자료는 자동으로 가져오지 않습니다. 별도로 여는 단일 `.r6` 파일은 기존처럼 원본에 저장되므로 실험에는 복사본을 쓰세요.
- 워크트리의 Git 관리 디렉터리에 처음 발급한 `r6-dev-id`를 보관합니다. 브랜치를 바꾸거나 빌드 캐시를 비워도 유지됩니다. 워크트리를 제거한 뒤 같은 경로에 다시 만들면 새 ID를 발급합니다. 베타와 운영 채널은 어디서 빌드해도 기존 채널의 데이터를 사용합니다.
- `./script/build_and_run.sh --with-sync`는 전용 서버를 앱과 함께 시작합니다. 첫 실행에 빈 포트를 할당하고 서버 데이터와 포트를 해당 앱의 `Server/`에 보존합니다. 인증 토큰은 실행할 때마다 새로 만들며 workkit이나 키체인을 사용하지 않습니다. 처음에는 **동기화 시작**을 눌러 연결하고, 재실행 때는 연결된 공간의 동기화를 이어갑니다.
- 서버는 앱이 종료되면 함께 멈춥니다. 저장한 포트가 사용 중이면 다른 서버에 접속하지 않고 시작을 중단합니다. 포트 사용이 끝난 뒤 다시 실행하세요. 기존 연결 정보에 주소가 들어 있으므로 `Server/port`를 변경하지 마세요.
- `./script/build_and_run.sh --stop`은 이 워크트리의 개발 앱 두 개만 종료하고 보관 경로를 출력합니다. 워크트리를 지워도 두 앱의 자료와 미전송 변경은 남습니다.

## 원본 dev와 베타·운영 앱을 처음 연결할 때

앱은 채널별로 `~/Library/Application Support/<번들 ID>/` 아래에 기본 워크스페이스를 만듭니다. 기존 `com.opqrapp.r6` 폴더와 키체인은 자동 이전하지 않습니다. 예전 앱의 창을 모두 닫은 뒤 필요한 파일을 직접 여세요. 개발·베타 실험에는 별도 사본을 사용하세요. 로컬 파일은 첫 연결까지 업로드하지 않습니다.

**파일 → 동기화 설정…**에서 대상 주소와 앱 이름을 확인하세요. 이 Mac에 workkit이 있으면 **workkit으로 동기화 시작**으로 기본 서버에 연결할 수 있습니다. 이 버튼은 해당 환경의 토큰을 읽고 기존 내용과 첨부를 올립니다. 수동 입력도 가능합니다. 다른 Mac에서는 같은 채널에서 **파일 → 서버에서 워크스페이스 가져오기…**로 ID를 입력해 새 사본을 받습니다.

연결 후에는 해당 위치의 macOS 키체인에서 인증 정보를 복원합니다. 패키지 이동이나 토큰 교체 후에는 **동기화 설정 → 토큰 설정…**에서 재연결하세요. 다른 환경에 연결된 패키지는 열지 않습니다. 기존 서버 주소를 바꾸거나 전송 대기 기록을 자동으로 지우지 않습니다.

## 운영자 설정

Python 3.11 이상과 uv, Go 1.27, OpenSSL, workkit의 fnox + age 환경을 사용합니다. `~/prjs/personal/workkit`에서 `./workkit env setup r6` 후 `./workkit env check r6`로 확인합니다. 새 Mac은 workkit의 age 개인키가 별도로 필요합니다.

- 원본 체크아웃에서만 `./script/server.sh dev run`으로 이 Mac의 8787 포트에 개발 서버를 띄웁니다. Control-C로 종료합니다.
- `infra`의 `EXE_TOKEN`은 [관리용 API 키](https://exe.dev/docs/https-api)입니다. `./workkit env set r6 EXE_TOKEN -e infra`의 숨김 입력으로 교체합니다. VM 생성 때 `new`, 준비 때 `share port`와 `ssh-key generate-api-key`, 평소에는 `ls`, `share show`, `ssh r6-beta`, `ssh r6-prod` 권한이 필요합니다. 삭제 권한은 필요 없습니다.
- `dev`, `beta`, `prod` 각각 독립적인 64자리 16진수 `R6_SYNC_TOKEN`을 저장합니다. VM에는 해당 채널 동기화 토큰만 설치합니다. 변경하면 서버도 다시 배포하세요.
- `init`은 누락된 `EXE_VM_TOKEN`만 [VM의 8787 포트로 제한](https://exe.dev/docs/https-tokens-for-vms)해 1년 기한으로 발급합니다. 만료 전 같은 제한의 새 값을 `./workkit env set r6 EXE_VM_TOKEN -e beta` 또는 `-e prod`로 교체하고 모든 Mac에서 재인증한 뒤 이전 키를 폐기합니다.
- 관리 키, 사용자 토큰과 복호화 키를 앱이나 배포 파일에 넣지 않습니다. r6 서버는 한 사용자의 모든 공간에 공통 토큰으로 접근하므로 외부 테스터에게 개인 토큰을 전달하지 마세요.

## 배포와 검증

저장소 루트에서 실행합니다. `init`은 없으면 VM을 생성합니다. 이미 있는 VM은 이름·채널 태그·비공개 상태를 확인합니다. [HTTPS 프록시](https://exe.dev/docs/proxy)의 대상만 8787로 지정합니다. 각 요청은 프록시의 `X-Exedev-Authorization`과 r6의 `Authorization`을 함께 사용합니다.

```sh
./script/server.sh beta init
./script/deploy.sh beta
./script/server.sh beta exercise
./script/server.sh prod init
./script/deploy.sh prod
./script/server.sh prod status
./script/server.sh prod verify
./script/server.sh prod logs
```

베타 배포는 Go 서버를 Linux x86_64용으로 빌드하고, 파일 전송 후 SHA-256을 비교합니다. 설치 도구는 기존 데이터가 있으면 서비스를 중지해 백업하고 새 서비스의 인증 응답을 확인합니다. 로컬 설치 실패 시 기존 프로그램과 설정을 복원합니다. 데이터는 자동으로 되돌리지 않습니다. 원격 프록시 확인에 실패한 경우에는 서비스 상태와 로그를 확인하세요.

`verify`는 임의 ID로 인증만 검사합니다. `exercise`는 베타에 시험 워크스페이스와 128 MiB 원본 하나를 남기며 재전송, 20초 대기, 백업에서 DB와 원본 읽기를 검사합니다. 운영 배포는 이 작업 폴더의 베타 배포에서 인증 검사를 통과한 바이너리와 설치 파일만 사용합니다. 두 VM은 데이터와 키가 독립적이며 같은 계정의 자원을 공유합니다.

## 백업 및 복구

`./script/server.sh prod backup`은 서비스를 잠시 멈춰 `/var/lib/r6-sync` 전체를 압축한 뒤 다시 시작합니다. 파일을 Mac의 `~/Library/Application Support/r6-backups/prod/`로 내려받아 해시를 대조하고, 이번 전송용 임시 사본만 VM에서 제거합니다. 업데이트 직전 백업은 VM의 `/var/backups/r6-sync/`에 남습니다. 베타는 `beta` 인수로 별도 보관합니다. 로컬 백업은 평문이므로 Mac의 접근 권한과 디스크 공간을 관리하세요.

운영 백업을 한 번 확인한 뒤 `python3 script/ops/daily_backup.py --install`로 이 Mac에 매일 04시 15분(현지 시각) launchd 작업을 설치합니다. 실행 시 Mac 로그인과 네트워크, 유효한 workkit 및 관리 키가 필요합니다. 백업 도구 변경 후 같은 명령으로 갱신합니다. 백업 폴더의 `daily.log`와 파일 날짜를 확인하세요. 자동으로 오래된 파일을 지우지 않습니다.

복구할 때는 원본 경로를 보존하고 새 빈 경로에 전체 압축을 풉니다. 각 `workspace.sqlite`의 `PRAGMA integrity_check`와 원본 해시를 확인하세요. 서버를 정지하고 검증한 복구 사본을 데이터 경로에 배치한 뒤 소유자를 `r6-sync`로 지정합니다. 서버를 시작해 새 로컬 사본으로 내려받고 기존 사본의 미전송 변경과 비교합니다.
