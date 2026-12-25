#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

base=$(git merge-base main HEAD)
git ls-files -z --cached --others --exclude-standard -- \
  'apps/*.swift' 'apps/*.blood' 'packages/*.swift' 'packages/*.blood' |
{
  failed=0
  while IFS= read -r -d '' file; do
    [[ -f "$file" && ! -L "$file" ]] || continue
    case "$file" in
      */.build/*|*/.blood/*|*/dist/*|*/[Gg]enerated/*|*.generated.*) continue ;;
      */[Vv]endor/*|*/[Tt]hird[Pp]arty/*) continue ;;
    esac

    # Count the last line even when it has no trailing newline.
    lines=$(awk 'END {print NR}' "$file")
    (( lines >= 300 )) || continue
    limit=400
    if (( lines > limit )) && git cat-file -e "$base:$file" 2>/dev/null; then
      previous=$(git show "$base:$file" | awk 'END {print NR}')
      if (( previous > limit )); then limit=$previous; fi
    fi
    if (( lines > limit )); then
      printf '%s: error: %d줄 (상한 %d줄). 기능별로 파일을 분리하세요.\n' "$file" "$lines" "$limit" >&2
      failed=1
    else
      printf '%s: warning: %d줄. 분리할 책임이 있는지 검토하세요.\n' "$file" "$lines" >&2
    fi
  done
  exit "$failed"
}
