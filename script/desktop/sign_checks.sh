#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

# CI runs tests before loading any release credentials.
if [[ ${CI:-} == true ]]; then exit 0; fi

identities=$(security find-identity -v -p codesigning |
  awk '$3 == "\"Apple" && $4 == "Development:" { print $2 }' | sort -u)
identity=${R6_CHECKS_SIGN_IDENTITY:-}
if [[ -n $identity ]]; then
  if [[ ! $identity =~ ^[[:xdigit:]]{40}$ ]] || ! grep -Fxiq "$identity" <<< "$identities"; then
    echo 'R6_CHECKS_SIGN_IDENTITY에 유효한 Apple Development 인증서의 SHA-1 지문을 지정하세요.' >&2
    exit 1
  fi
elif [[ -z $identities ]]; then
  echo '유효한 Apple Development 인증서가 없어 checks의 임시 서명을 유지합니다.' >&2
  exit 0
elif [[ $identities == *$'\n'* ]]; then
  echo 'Apple Development 인증서가 여러 개입니다. R6_CHECKS_SIGN_IDENTITY에 사용할 인증서의 SHA-1 지문을 지정하세요.' >&2
  exit 1
else
  identity=$identities
fi

codesign --force --sign "$identity" --timestamp=none --identifier com.opqrapp.r6.checks .build/checks
codesign --verify --strict .build/checks
