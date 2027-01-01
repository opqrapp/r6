# 전용 Tart VM에서 UI 검사하기

기본 [UI 검사](../README.md#검증)는 로컬 Mac에서 실행합니다. `uidone`, `./script/test.sh`, `apps/desktop/Tests/EditingAudit/run.sh`, `./script/build_and_run.sh --verify`는 VM을 시작하지 않습니다. 맥앱 배포 전 검증도 로컬 Mac에서 진행합니다. [배포용 Tart 러너](../AGENTS.md#맥앱-배포용-로컬-tart-vm)는 별도 절차를 따릅니다.

사용자가 전용 VM 검사를 별도로 요청했을 때만 `./script/ui-vm`으로 Mac에서 빌드한 파일을 Tart의 전용 게스트에 전달합니다. 개발 앱, 검사 창, 전용 서버는 게스트 안에서 실행됩니다. 사용자가 작업하는 Mac에는 VM 창을 띄우지 않고 소리와 클립보드도 공유하지 않습니다.

## 처음 준비할 때

Apple Silicon Mac, macOS 26 이상, Python 3.9 이상, [Tart](https://tart.run/quick-start/)와 [앱 빌드 도구](../README.md#macos-앱-실행)가 필요합니다. 이 구성은 호스트 전용 네트워크를 지원하는 Tart 2.43.0에서 확인했습니다. 기존 `~/Library/Application Support/r6-runner/bin/tart`가 있으면 그 실행 파일을 사용하고 그 외에는 PATH에서 찾습니다.

```sh
./script/ui-vm setup
./script/ui-vm status
```

`setup`은 Mac 사용자마다 한 번 실행합니다. [실험에 사용한 공개 Tahoe 이미지](../script/ui_vm/session.py)가 로컬 캐시에 있으면 APFS에서 복제합니다. 없으면 `ghcr.io/cirruslabs/macos-tahoe-base:latest`를 내려받으므로 네트워크와 수십 GB의 여유 공간이 필요합니다. 원본이 있으면 그대로 둡니다. 배포용 VM이나 GitHub 러너는 시작하거나 등록하지 않습니다.

## 게스트에서 검사하기

같은 워크트리에서 빌드한 최신 파일을 사용합니다. 아래 명령은 소스를 빌드하지 않습니다. 예를 들어 전체 검사 프로그램을 UI 실행 없이 준비하려면 먼저 `./script/test.sh --no-ui`를 실행하세요. 편집기 검사 파일만 창을 열지 않고 준비하려면 `./apps/desktop/BloodUI/build.sh --audit`을 실행하세요. [실행 옵션](../apps/desktop/Tests/EditingAudit/README.md)은 로컬 검사와 같습니다.

```sh
./script/ui-vm checks
./script/ui-vm checks --sync --no-motion
./script/ui-vm checks --panes
./script/ui-vm audit --no-motion --trial 42 7
```

검증용 임시 앱이 준비되어 있으면 `./script/ui-vm app "/절대/경로/Dev.app"`으로 실행·종료를 확인할 수 있습니다. 전용 서버를 포함하고 일회용 식별자가 있는 검증용 번들만 지정하세요. 동기화 앱은 실제 Google 로그인 없이 메인 창의 로그인 안내를 확인합니다.

환경변수가 필요한 검사는 저장소의 fnox 규칙을 따릅니다. 네트워크는 호스트 전용입니다. 게스트에서는 테스트 계정과 전용 로컬 서버를 사용합니다.

## 세션 수명과 오류 확인

- `./script/ui-vm checks`, `audit`, `app`은 필요할 때 게스트를 시작하고 검사 전에 로그인한 사용자, 가상 화면, 전면 앱을 확인합니다. 미리 시작하려면 `./script/ui-vm start`를 사용하세요. `start`는 화면 준비를 기다리지 않습니다.
- Mac 사용자 한 명의 모든 워크트리가 2코어·4GiB VM 한 대를 사용합니다. UI 검사와 앱 확인은 차례로 실행합니다. 같은 워크트리에서 같은 빌드 출력을 동시에 덮어쓰지 마세요.
- `~/Library/Application Support/r6-ui-vm/`에 전용 원본과 작업용 복제본, 잠금 파일, `session.log`를 보관합니다. 매회 [필요한 파일](../script/ui_vm/payload.sh)만 읽기 전용으로 전달하고 게스트 임시 폴더에 복사합니다. 각 검사에는 임시 홈 또는 일회용 앱 식별자를 사용합니다.
- 10분 동안 사용하지 않으면 게스트에 정상 종료를 요청합니다. 다음 기동 때는 원본에서 새로 복제합니다. 바로 종료하려면 `./script/ui-vm stop`을 사용하세요. 다른 검사가 진행 중이면 종료를 거부합니다.
- 검사가 실패하면 명령 출력과 `./script/ui-vm status`, 기동 로그 `session.log`를 확인하세요. 게스트 실행이 끊기면 작업이 겹치지 않도록 정상 종료를 요청합니다. Mac에서 같은 UI 검사를 자동으로 재시도하지 않습니다.
- Mac에서 앱을 직접 보려는 사용자는 **Run**이나 `./script/build_and_run.sh`를 사용합니다. [실제 한글 입력기 확인](../README.md#검증)은 별도 수동 검증 항목입니다.
