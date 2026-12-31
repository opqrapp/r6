#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."

usage() {
  echo "usage: $0 checks|audit|app /empty/directory [/path/to/Dev.app]" >&2
  exit 2
}

[[ $# == 2 || $# == 3 ]] || usage
target=$2
[[ $target == /* && -d $target && ! -L $target ]] || usage
shopt -s dotglob nullglob
entries=("$target"/*)
[[ ${#entries[@]} == 0 ]] || usage

# Preserve project-relative resource paths without sharing the checkout or build cache.
files=(apps/desktop/Vendor/NanumSquareNeo/NanumSquareNeoOTF-{Rg,Bd,Eb}.otf)
case "$1" in
  checks)
    files+=(
      .build/{checks,r6-sync-server,r6-test-fixture}
      Tests/WorktreeDev/profiles.sh
      script/desktop_resources.sh
      apps/desktop/Info.plist
      apps/desktop/Resources/Brand/AppIconDev.icns
      apps/desktop/Resources/Brand/GoogleSignIn.png
      packages/desktop-ui/Resources/{UI3.md,Inter/LICENSE.txt,Inter/Inter-{Regular,Medium,SemiBold}.ttf}
      apps/desktop/Vendor/{SyntaxGrammars,NanumSquareNeo}/LICENSE
    ) ;;
  audit) files+=(.build/editing-audit) ;;
  app)
    [[ $# == 3 && $3 == /*.app && -d $3 && ! -L $3 ]] || usage
    [[ -x "$3/Contents/MacOS/r6" && -f "$3/Contents/Info.plist" ]] || usage
    cp -R "$3" "$target/Dev.app"
    exit ;;
  *) usage ;;
esac
[[ $# == 2 ]] || usage
for file in "${files[@]}"; do
  if [[ ! -f $file || -L $file || ( $file == .build/* && ! -x $file ) ]]; then
    echo "검증 VM으로 보낼 파일을 확인하세요. $file" >&2
    exit 1
  fi
  mkdir -p "$target/${file%/*}"
  cp "$file" "$target/$file"
done
cp script/ui_vm/run.sh "$target/run.sh"
