#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/structure.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/script"
cp script/check_structure.sh script/swift_sources.sh "$fixture/script/"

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

# Exercise the same source discovery as the app and both test executables.
source ./script/swift_sources.sh
mkdir -p 'apps/desktop/Sources/Feature A' apps/desktop/Tests/{Editor,EditingAudit}
view='apps/desktop/Sources/Feature A/View.swift'
touch "$view" apps/desktop/main.swift apps/desktop/Tests/{main,Editor/Check,EditingAudit/main}.swift
collect_swift_sources app
[[ ${#sources[@]} == 2 && ${sources[0]} == "$view" && ${sources[1]} == apps/desktop/main.swift ]]
collect_swift_sources checks
[[ ${#sources[@]} == 3 && ${sources[1]} == apps/desktop/Tests/Editor/Check.swift && ${sources[2]} == apps/desktop/Tests/main.swift ]]
collect_swift_sources audit
[[ ${#sources[@]} == 2 && ${sources[1]} == apps/desktop/Tests/EditingAudit/main.swift ]]
touch apps/desktop/Tests/Editor/View.swift
if collect_swift_sources checks 2>result; then
  echo 'Expected duplicate Swift filenames to fail' >&2
  exit 1
fi
grep -Fq 'Editor/View.swift' result
echo 'Swift 소스 수집 검사 통과'
