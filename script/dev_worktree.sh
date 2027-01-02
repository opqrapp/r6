# Source at the checkout root. A branch rename or a clean build must keep this identity.
dev_git_dir=$(git rev-parse --absolute-git-dir)
dev_common_dir=$(git rev-parse --path-format=absolute --git-common-dir)
linked_dev=false
if [[ ! "$dev_git_dir" -ef "$dev_common_dir" ]]; then
  linked_dev=true
fi

# Finder launches the helper without the developer's shell PATH. Only the
# executable location and this app's registered scheme belong in the build.
sync_invitation_flags() {
  local scheme=$1 fnox_path
  fnox_path=$(command -v fnox || true)
  if [[ -z $fnox_path || $fnox_path == */shims/fnox ]]; then
    fnox_path=$(mise which fnox 2>/dev/null || true)
  fi
  if [[ $fnox_path != /* || ! -x $fnox_path || $fnox_path == *"'"* ]]; then
    echo "fnox 실행 파일을 찾지 못해 개발 앱의 초대 메일 발송을 끕니다." >&2
    return 0
  fi
  printf "%s" "-X main.developmentScheme=$scheme -X 'main.developmentFnox=$fnox_path'"
}

worktree_dev_id() (
  set -e
  file="$dev_git_dir/r6-dev-id"
  if [[ ${1:-} == demo ]]; then file="$dev_git_dir/r6-demo-id"; fi
  if [[ ${1:-} == requests ]]; then file="$dev_git_dir/r6-requests-id"; fi
  if [[ ! -e "$file" ]]; then
    # Concurrent first builds must agree on a single, complete UUID.
    candidate=$(mktemp "$file.XXXXXXXX")
    trap 'unlink "$candidate"' EXIT
    uuidgen > "$candidate"
    if ! ln "$candidate" "$file" 2>/dev/null && [[ ! -f "$file" ]]; then
      echo "워크트리 식별자를 저장하지 못했습니다. $file" >&2
      exit 1
    fi
  fi
  if [[ ! -f "$file" || -L "$file" ]] ||
      ! id=$(cat "$file") ||
      [[ ! "$id" =~ ^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$ ]]; then
    echo "워크트리 식별자가 올바르지 않습니다. $file" >&2
    exit 1
  fi
  echo "$id"
)
