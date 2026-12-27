# macOS UI 검증

Mac에서 빌드하고 Tart의 전용 게스트에서 검사합니다. 개발 앱, 검사 창, 전용 서버는 게스트 안에서 실행됩니다. 사용자가 작업하는 Mac에는 VM 창을 띄우지 않고 소리와 클립보드도 공유하지 않습니다.

## 처음 준비할 때

Apple Silicon Mac, macOS 26 이상, Python 3.9 이상, [Tart](https://tart.run/quick-start/)와 [앱 빌드 도구](../README.md#macos-앱-실행)가 필요합니다. 이 구성은 호스트 전용 네트워크를 지원하는 Tart 2.43.0에서 확인했습니다. 기존 `~/Library/Application Support/r6-runner/bin/tart`가 있으면 그 실행 파일을 사용하고 그 외에는 PATH에서 찾습니다.

```sh
./script/ui-vm setup
./script/ui-vm status
```

`setup`은 Mac 사용자마다 한 번 실행합니다. [실험에 사용한 공개 Tahoe 이미지](../script/ui_vm/session.py)가 로컬 캐시에 있으면 APFS에서 복제합니다. 없으면 `ghcr.io/cirruslabs/macos-tahoe-base:latest`를 내려받으므로 네트워크와 수십 GB의 여유 공간이 필요합니다. 원본이 있으면 그대로 둡니다. 배포용 VM이나 GitHub 러너는 시작하거나 등록하지 않습니다.

## 코드를 변경했을 때

| 확인 대상 | 명령 |
|---|---|
| 전체 검사 | `./script/test.sh` |
| 동기화와 협업 | `./script/test.sh --sync --no-motion` |
| 편집기와 화면 표시 | `apps/desktop/Tests/EditingAudit/run.sh` |
| 앱의 전면 창과 전용 서버 실행·종료 | `./script/build_and_run.sh --verify` |
| 동기화 앱 로그인 창과 전용 서버 실행·종료 | `./script/build_and_run.sh --verify --with-sync` |

환경변수가 필요한 검사는 저장소의 fnox 규칙을 따릅니다. 네트워크는 호스트 전용입니다. 게스트에서는 테스트 계정과 전용 로컬 서버를 사용합니다. 동기화 앱의 실행 확인은 실제 Google 로그인을 수행하지 않습니다.

빌드부터 다시 할 필요가 없으면 **같은 워크트리에서** 아래처럼 기존 검사 파일을 재사용합니다. 소스가 바뀌면 위 명령으로 새로 빌드하세요.

```sh
./script/ui-vm checks --panes
./script/ui-vm audit --no-motion --trial 42 7
```

## 세션 수명과 오류 확인

- 검증 스크립트가 `./script/ui-vm start`로 VM 기동을 요청한 뒤 로컬 빌드를 진행합니다. `start`는 화면 준비를 기다리지 않습니다. 실제 검사 직전에 로그인한 사용자, 가상 화면, 전면 앱을 확인합니다.
- Mac 사용자 한 명의 모든 워크트리가 2코어·4GiB VM 한 대를 사용합니다. UI 검사와 앱 확인은 차례로 실행합니다. 같은 워크트리에서 같은 빌드 출력을 동시에 덮어쓰지 마세요.
- `~/Library/Application Support/r6-ui-vm/`에 전용 원본과 작업용 복제본, 잠금 파일, `session.log`를 보관합니다. 매회 [필요한 파일](../script/ui_vm/payload.sh)만 읽기 전용으로 전달하고 게스트 임시 폴더에 복사합니다. 각 검사에는 임시 홈 또는 일회용 앱 식별자를 사용합니다.
- 10분 동안 사용하지 않으면 게스트에 정상 종료를 요청합니다. 다음 기동 때는 원본에서 새로 복제합니다. 바로 종료하려면 `./script/ui-vm stop`을 사용하세요. 다른 검사가 진행 중이면 종료를 거부합니다.
- 검사가 실패하면 명령 출력과 `./script/ui-vm status`, 기동 로그 `session.log`를 확인하세요. 게스트 실행이 끊기면 작업이 겹치지 않도록 정상 종료를 요청합니다. Mac에서 같은 UI 검사를 자동으로 재시도하지 않습니다.
- GitHub Actions의 격리된 macOS 러너는 그 안에서 직접 검사합니다. Mac에서 앱을 직접 보려는 사용자는 **Run**이나 `./script/build_and_run.sh`를 사용합니다. [실제 한글 입력기 확인](../README.md#검증)은 별도 수동 검증 항목입니다.
