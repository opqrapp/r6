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

# AppKit owns the host and system services. Product controls belong in Blood.
# Keep a ceiling for the remaining legacy controls until their screens migrate.
native=apps/desktop/BloodUI/Native
if [[ -d "$native" ]]; then
  find "$native" -type f \( -name '*.m' -o -name '*.mm' -o -name '*.h' \) -exec awk '
    BEGIN {
      remaining["LocalLinks.m", "NSButton"] = 3
      remaining["LocalLinks.m", "NSTextField"] = 2
      remaining["LocalLinks.m", "NSPopover"] = 1
      remaining["LocalLinks.m", "NSStackView"] = 2
      remaining["LocalLinks.m", "NSScrollView"] = 1
      remaining["PageWindow.m", "NSButton"] = 6
      remaining["PageWindow.m", "NSTextField"] = 1
      remaining["PageWindow.m", "NSStackView"] = 1
      remaining["PageImportWindow.m", "NSProgressIndicator"] = 1
    }
    {
      file = FILENAME
      sub(/^apps\/desktop\/BloodUI\/Native\//, "", file)
      line = $0
      while (match(line, /\[[[:space:]]*NS(Button|Popover|TableView|PopUpButton|SearchField|TextField|OutlineView|Switch|ComboBox|Slider|SegmentedControl|StackView|Box|ColorWell|ProgressIndicator|TabView|Form|Matrix|ScrollView|DatePicker)[[:space:]]/)) {
        name = substr(line, RSTART, RLENGTH)
        gsub(/[[:space:]\[]/, "", name)
        if (--remaining[file, name] < 0) {
          printf "%s:%d: error: %s 대신 Blood Desk UI의 Figma UI3 컴포넌트를 사용하세요.\n", FILENAME, FNR, name
          failed = 1
        }
        line = substr(line, RSTART + RLENGTH)
      }
    }
    END { exit failed }
  ' {} + >&2
fi
