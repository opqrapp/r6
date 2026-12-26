#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/sign-checks.XXXXXXXX")
trap 'find "$fixture" -depth -delete' EXIT
mkdir -p "$fixture"/{script/desktop,bin,.build}
cp script/desktop/sign_checks.sh "$fixture/script/desktop/"
cd "$fixture"
touch .build/checks

# No access to the developer's keychain or signing keys.
export PATH="$PWD/bin:$PATH"
unset CI R6_CHECKS_SIGN_IDENTITY
cat > bin/security <<'EOF'
#!/bin/bash
[[ $* == "find-identity -v -p codesigning" ]] || exit 1
cat identities
EOF
cat > bin/codesign <<'EOF'
#!/bin/bash
echo "$*" >> calls
[[ $1 != "${FAIL_STEP:-}" ]]
EOF
chmod +x bin/security bin/codesign

sign=./script/desktop/sign_checks.sh
first=1111111111111111111111111111111111111111
second=2222222222222222222222222222222222222222
CI=true "$sign"
if "$sign" 2>error; then exit 1; fi  # Missing fixture makes the keychain query fail.
echo "  1) $first \"Developer ID Application: Release Team\"" > identities
"$sign" 2>error
if R6_CHECKS_SIGN_IDENTITY=$first "$sign" 2>error; then exit 1; fi
[[ ! -e calls ]]

echo "  2) $second \"Apple Development: Test User (ABC)\"" >> identities
"$sign"
[[ $(head -1 calls) == "--force --sign $second --timestamp=none --identifier com.opqrapp.r6.checks .build/checks" ]]
[[ $(tail -1 calls) == "--verify --strict .build/checks" ]]
if FAIL_STEP=--force "$sign"; then exit 1; fi
[[ $(wc -l < calls) -eq 3 ]]
if FAIL_STEP=--verify "$sign"; then exit 1; fi

echo "  3) $first \"Apple Development: Other User (XYZ)\"" >> identities
if "$sign" 2>error; then exit 1; fi
grep -Fq R6_CHECKS_SIGN_IDENTITY error
R6_CHECKS_SIGN_IDENTITY=$first "$sign"
[[ $(tail -2 calls | head -1) == "--force --sign $first "* ]]
echo 'checks 개발용 인증서 선택과 서명 실패 처리 검사 통과'
