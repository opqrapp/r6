# Source at the checkout root. A branch rename or a clean build must keep this identity.
dev_git_dir=$(git rev-parse --absolute-git-dir)
dev_common_dir=$(git rev-parse --path-format=absolute --git-common-dir)
linked_dev=false
if [[ ! "$dev_git_dir" -ef "$dev_common_dir" ]]; then
  linked_dev=true
fi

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
