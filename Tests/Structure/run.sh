#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/structure.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/script"
cp script/check_structure.sh apps/desktop/BloodUI/sources.sh "$fixture/script/"
ui=apps/desktop/BloodUI
source "$ui/sources.sh"
desktop_sources "$ui"
# Fixtures are shared with the component gallery. Keep the rest test-only.
printf '%s\n' "${sources[@]}" | grep "^$ui/" | grep -v '/Tests/' | LC_ALL=C sort > "$fixture/build"
find "$ui" -mindepth 2 -type f -name '*.blood' ! -path '*/Tests/*' ! -path '*/.*/*' |
  LC_ALL=C sort > "$fixture/files"
diff -u "$fixture/build" "$fixture/files"
check_blood_basenames "${sources[@]}" "$ui"/Tests/{*_tests,Driver/*,Integration/*,PaneParity/*}.blood \
  Tests/WorktreeDev/{Demo*,Transfers/demo}.blood
if find apps/desktop packages Tests script -type f -iname '*.swift' ! -path '*/.*/*' | grep .; then
  echo '데스크톱 소스와 검사는 Blood와 Objective-C로 관리하세요.' >&2
  exit 1
fi
echo 'Blood 데스크톱 빌드 목록 검사 통과'

# Only the canonical name of a tagged row should reach the app.
terms="$ui/Inspection/terms.awk"
row='| **이름 / 별칭** <!-- ui:Example --> | 위치 | 설명 |'
printf '%s\n' "$row" '| **동작** | 위치 | 설명 |' | awk -f "$terms" > "$fixture/terms"
grep -Fq '.Example => "이름"' "$fixture/terms"
for bad in "$row" "${row/Example/Other}" "${row/이름/중복}" \
    '| **별도** <!-- ui:not-valid --> | | |' '| **$code** <!-- ui:Unsafe --> | | |'; do
  if printf '%s\n' "$row" "$bad" | awk -f "$terms" > /dev/null 2>&1; then
    echo "잘못된 UI 용어 행을 허용했습니다. $bad" >&2
    exit 1
  fi
done
echo 'UI 용어 사전 표시명과 중복 검사 통과'

# Isolate the baseline and feature history from the developer's repository.
cd "$fixture"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q -b main --template=
git config user.name Test
git config user.email test@example.invalid
mkdir -p apps/Tests packages/Feature/Generated packages/Vendor
write_lines() {
  awk -v n="$1" 'BEGIN { for (i=0; i<n; i++) print "" }' > "$2"
}
write_lines 402 apps/Legacy.swift
write_lines 400 packages/Feature/Rule.blood
git add apps packages
git commit -qm baseline
git switch -qc feature

write_lines 299 apps/Short.swift
write_lines 300 'apps/Tests/Space Test.swift'
write_lines 401 packages/Feature/Generated/File.swift
write_lines 401 packages/Vendor/File.blood
./script/check_structure.sh 2>result
grep -Fq 'Space Test.swift: warning: 300줄' result
grep -Fq 'Rule.blood: warning: 400줄' result
grep -Fq 'Legacy.swift: warning: 402줄' result
[[ $(wc -l <result) -eq 3 ]]

write_lines 401 apps/Legacy.swift
./script/check_structure.sh 2>result

native=apps/desktop/BloodUI/Native
mkdir -p "$native"
printf '%s\n' 'NSPopover *p = [NSPopover new];' > "$native/Review.m"
if ./script/check_structure.sh 2>result; then
  echo 'Expected a new AppKit product control to fail' >&2
  exit 1
fi
grep -Fq 'Review.m:1: error: NSPopover' result
printf '%s\n' 'NSOpenPanel *picker = [NSOpenPanel openPanel];' > "$native/Review.m"
./script/check_structure.sh 2>result
echo 'Figma UI3 제품 컨트롤 검사 통과'

write_lines 403 apps/Legacy.swift
git commit -qam growth
printf 'no newline' >> packages/Feature/Rule.blood
write_lines 401 apps/Tests/New.swift
if ./script/check_structure.sh 2>result; then
  echo 'Expected oversized files to fail' >&2
  exit 1
fi
grep -Fq 'Legacy.swift: error: 403줄 (상한 402줄)' result
grep -Fq 'Rule.blood: error: 401줄 (상한 400줄)' result
grep -Fq 'New.swift: error: 401줄 (상한 400줄)' result
echo '파일 길이 검사 통과'

source ./script/sources.sh
view='apps/desktop/Tests/Feature A/View.blood'
check_blood_basenames "$view" apps/desktop/Tests/Standalone.blood
if check_blood_basenames "$view" apps/desktop/Tests/Editor/view.blood 2>result; then
  echo 'Expected duplicate Blood filenames to fail' >&2
  exit 1
fi
grep -Fq 'Editor/view.blood' result
echo 'Blood 소스 이름 충돌 검사 통과'
