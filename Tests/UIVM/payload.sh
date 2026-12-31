#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/VM 검사.XXXXXXXX")
trap 'find "$fixture" -depth -delete' EXIT
mkdir -p "$fixture"/{.build,checks,audit,app,Tests/WorktreeDev,Tests/DesktopUpdates,Tests/Structure,script/ui_vm,apps/desktop}
cp script/ui-native "$fixture/script/"
cp script/ui_vm/{payload,run}.sh "$fixture/script/ui_vm/"
cp Tests/WorktreeDev/profiles.sh "$fixture/Tests/WorktreeDev/"
cp script/desktop_resources.sh "$fixture/script/"
cp apps/desktop/Info.plist "$fixture/apps/desktop/"
mkdir -p "$fixture"/{apps/desktop/Tests/EditingAudit,apps/server,Tests/UIVM,script/desktop,bin}
cp script/test.sh "$fixture/script/checks-driver.sh"
cp apps/desktop/Tests/EditingAudit/run.sh "$fixture/apps/desktop/Tests/EditingAudit/"
cd "$fixture"

fonts=(apps/desktop/Vendor/NanumSquareNeo/NanumSquareNeoOTF-{Rg,Bd,Eb}.otf)
resources=(
  apps/desktop/Resources/Brand/AppIconDev.icns
  apps/desktop/Resources/Brand/GoogleSignIn.png
  packages/desktop-ui/Resources/{UI3.md,Inter/LICENSE.txt,Inter/Inter-{Regular,Medium,SemiBold}.ttf}
  apps/desktop/Vendor/{SyntaxGrammars,NanumSquareNeo}/LICENSE
)
for path in "${fonts[@]}" "${resources[@]}"; do
  mkdir -p "${path%/*}"
  echo "$path" > "$path"
done
touch .build/unrelated fnox.local.toml apps/desktop/Vendor/NanumSquareNeo/extra.otf
export calls="$fixture/calls"
cat > .build/checks <<'FAKE'
#!/bin/bash
set -euo pipefail
[[ -d $CFFIXED_USER_HOME && $CFFIXED_USER_HOME == "$PWD/.build/"* ]]
if [[ ${1:-} == --check-worktree ]]; then
  [[ $CFFIXED_USER_HOME == "$PWD/.build/profile."* ]]
  [[ -x "${0%/MacOS/r6}/Helpers/r6-sync-server" ]]
  [[ -e "${0%/MacOS/r6}/Resources/Fonts/NanumSquareNeoOTF-Bd.otf" ]]
  [[ -e "${0%/MacOS/r6}/Resources/Fonts/Inter-Medium.ttf" ]]
  [[ -e "${0%/MacOS/r6}/Resources/UI3.md" ]]
else
  [[ $CFFIXED_USER_HOME == "$PWD/.build/checks-home."* ]]
fi
{
  printf '%s' "${0##*/}"
  for arg in "$@"; do printf ' [%s]' "$arg"; done
  printf '\n'
} >> "$calls"
if [[ ${fail_at:-} == "${0##*/}" ]]; then exit 37; fi
FAKE
chmod +x .build/checks
for helper in r6-sync-server r6-test-fixture editing-audit; do cp .build/checks ".build/$helper"; done

# Unexpected files include hidden settings or old test runs.
assert_files() {
  local directory=$1
  shift
  printf '%s\n' "$@" | sort > expected
  (cd "$directory" && find . -type f | sed 's|^\./||' | sort) > actual
  diff -u expected actual
}
payload=script/ui_vm/payload.sh
/bin/bash "$payload" checks "$fixture/checks"
checks_files=(
  run.sh .build/{checks,r6-sync-server,r6-test-fixture}
  Tests/WorktreeDev/profiles.sh script/desktop_resources.sh apps/desktop/Info.plist
  "${fonts[@]}" "${resources[@]}"
)
assert_files checks "${checks_files[@]}"
/bin/bash "$payload" audit "$fixture/audit"
assert_files audit run.sh .build/editing-audit "${fonts[@]}"
bundle="$fixture/시험 Dev.app"
mkdir -p "$bundle/Contents/MacOS"
cp .build/checks "$bundle/Contents/MacOS/r6"
cp apps/desktop/Info.plist "$bundle/Contents/"
/bin/bash "$payload" app "$fixture/app" "$bundle"
assert_files app Dev.app/Contents/{MacOS/r6,Info.plist}
[[ -x app/Dev.app/Contents/MacOS/r6 ]]

(cd checks && /bin/bash run.sh checks)
(cd checks && /bin/bash run.sh checks --panes --sync --no-motion --sync-keychain)
(cd audit && /bin/bash run.sh audit --trial 20 3 "한 인수")
diff -u - "$calls" <<'EXPECTED'
checks
r6 [--check-worktree] [local]
r6 [--check-worktree] [--local-login] [local]
r6 [--check-worktree] [--restart] [local]
checks [--panes] [--sync] [--no-motion] [--sync-keychain]
r6 [--check-worktree] [--panes] [--sync] [--no-motion] [--sync-keychain] [local]
r6 [--check-worktree] [--local-login] [local]
r6 [--check-worktree] [--restart] [local]
r6 [--check-worktree] [--panes] [--sync] [--no-motion] [--sync-keychain] [sync]
r6 [--check-worktree] [--restart] [sync]
editing-audit [--trial] [20] [3] [한 인수]
EXPECTED

(cd checks && LC_ALL=C /bin/bash run.sh checks --history-memory) 2>memory
grep -q 'maximum resident set size' memory
for stage in checks r6 editing-audit; do
  mode=checks
  if [[ $stage == editing-audit ]]; then mode=audit; fi
  status=0
  (cd "$mode" && fail_at="$stage" /bin/bash run.sh "$mode") || status=$?
  [[ $status == 37 ]]
done
[[ -z $(find checks/.build audit/.build -mindepth 1 -type d) ]]
if /bin/bash "$payload" audit "$fixture/checks" 2>error; then exit 1; fi
mkdir empty
ln -s r6-sync-server .build/replaced
mv .build/replaced .build/checks
if /bin/bash "$payload" checks "$fixture/empty" 2>error; then exit 1; fi

# Test the native runner on a fake checkout without a VM command.
git init -q .
: > "$calls"
./script/ui-native checks --panes "한 인수" >native.log
[[ $(head -1 "$calls") == 'checks [--panes] [한 인수]' ]]
: > "$calls"
status=0
fail_at=editing-audit ./script/ui-native audit --trial 1 3 >>native.log || status=$?
[[ $status == 37 && $(cat "$calls") == 'editing-audit [--trial] [1] [3]' ]]
if ./script/ui-native app "$bundle" >>native.log 2>error; then exit 1; fi

# Exercise the build drivers with fake tools and verify argument and exit status propagation.
export PATH="$PWD/bin:$PATH"
mkdir -p apps/desktop/BloodUI packages/desktop-ui script/performance/macpages
for path in apps/desktop/BloodUI/build.sh bin/{go,python3,xcrun} script/{check_structure,desktop/sign_checks,performance/macpages/check}.sh \
            Tests/WorktreeDev/{run,sign_checks}.sh Tests/{Structure,DesktopUpdates}/run.sh Tests/UIVM/payload.sh; do
  printf '#!/bin/bash\nexit 0\n' > "$path"
  chmod +x "$path"
done
cat > packages/desktop-ui/build.sh <<'MOCK'
#!/bin/bash
[[ $# == 1 && $1 == --test ]] || exit 1
echo deskui >> "$calls"
MOCK
chmod +x packages/desktop-ui/build.sh
cat > apps/desktop/BloodUI/build.sh <<'MOCK'
#!/bin/bash
case "$1" in
  --checks|--audit) echo build >> "$calls" ;;
  --test) ;;
  *) exit 1 ;;
esac
MOCK
cat > script/ui-native <<'MOCK'
#!/bin/bash
echo "native $*" >> "$calls"
exit 41
MOCK
printf '#!/bin/bash\nexit 0\n' > script/build_core.sh
chmod +x script/ui-native script/build_core.sh
for mode in checks audit; do
  driver=script/checks-driver.sh
  expected=$'deskui\nbuild'
  if [[ $mode == audit ]]; then
    driver=apps/desktop/Tests/EditingAudit/run.sh
    expected=build
  fi
  for actions in false true; do
    : > "$calls"
    status=0
    GITHUB_ACTIONS=$actions /bin/bash "$driver" --no-motion || status=$?
    [[ $status == 41 && $(cat "$calls") == "$expected"$'\n'"native $mode --no-motion" ]]
  done
done
: > "$calls"
GITHUB_ACTIONS=true /bin/bash script/checks-driver.sh --no-ui >build.log
[[ $(cat "$calls") == $'deskui\nbuild' ]]
if /bin/bash script/checks-driver.sh --no-motion --no-ui 2>error; then exit 1; fi
[[ $(cat "$calls") == $'deskui\nbuild' ]]
echo 'UI 검사 파일 범위와 임시 홈, 인수 전달, 네이티브 검사와 배포 시 UI 생략 확인'
