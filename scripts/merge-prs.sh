#!/usr/bin/env bash
#
# Interactively pick open pull requests with fzf and squash-merge them.
#
# Requires: gh (authenticated), fzf
set -euo pipefail

LIMIT=100
DRY_RUN=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Interactively select open PRs with fzf and squash-merge them, deleting the
source branch afterwards.

OPTIONS:
  -l, --limit N   Number of PRs to fetch (default: $LIMIT)
  -n, --dry-run   Show what would be merged, merge nothing
  -h, --help      Show this help message

KEYS:
  TAB     Mark/unmark a PR
  ENTER   Merge the marked PRs
  ESC     Abort

EXAMPLES:
  $(basename "$0")
  $(basename "$0") --limit 300
  $(basename "$0") --dry-run
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  -l | --limit)
    LIMIT="${2:?--limit needs a value}"
    shift 2
    ;;
  -n | --dry-run)
    DRY_RUN=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "unknown option: $1" >&2
    usage >&2
    exit 2
    ;;
  esac
done

for dep in gh fzf; do
  command -v "$dep" >/dev/null 2>&1 || die "'$dep' not found in PATH"
done

gh auth status >/dev/null 2>&1 || die "gh is not authenticated (run 'gh auth login')"

selected="$(
  gh pr list --limit "$LIMIT" --json number,title,author,isDraft \
    --jq '.[] | [(.number | tostring), .title, .author.login, (if .isDraft then "draft" else "ready" end)] | @tsv' |
    fzf --multi \
      --delimiter='\t' \
      --with-nth=1,2 \
      --header='TAB: mark  ENTER: squash-merge marked  ESC: abort' \
      --preview='gh pr view {1}' \
      --preview-window='right,60%,wrap'
)" || true

if [[ -z "$selected" ]]; then
  echo "Nothing selected."
  exit 0
fi

numbers=()
while IFS=$'\t' read -r number _rest; do
  [[ -n "$number" ]] && numbers+=("$number")
done <<<"$selected"

echo "Selected ${#numbers[@]} PR(s): #$(printf '%s #' "${numbers[@]}" | sed 's/ #$//')"

if [[ "$DRY_RUN" == true ]]; then
  echo "Dry run, not merging."
  exit 0
fi

read -r -p "Squash-merge and delete branches? [y/N] " answer
case "$answer" in
[yY] | [yY][eE][sS]) ;;
*)
  echo "Aborted."
  exit 0
  ;;
esac

failed=()
for number in "${numbers[@]}"; do
  echo "==> #$number"
  # Merges run sequentially on purpose: parallel squash merges into the same
  # base branch race against branch protection and "branch out of date" checks.
  if ! gh pr merge "$number" --squash --delete-branch; then
    failed+=("$number")
  fi
done

if ((${#failed[@]} > 0)); then
  echo "Failed to merge: #$(printf '%s #' "${failed[@]}" | sed 's/ #$//')" >&2
  exit 1
fi

echo "Done."
