#!/usr/bin/env bash
# Tag the tip of `main` as a site release and push the tag. The Site release
# workflow then checks that commit and deploys it to production. Tags are
# `site-YYYY.MM.DD` in UTC, with `.2`, `.3`, ... for later releases that day.
set -euo pipefail

usage="usage: just site::release [--dry-run]"
dry_run=false
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    -h | --help) printf '%s\n' "$usage"; exit 0 ;;
    *) printf 'unknown argument %s\n%s\n' "$arg" "$usage" >&2; exit 2 ;;
  esac
done

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

branch="$(git branch --show-current)"
[[ "$branch" == "main" ]] || fail "release from main, not from ${branch:-a detached HEAD}"
[[ -z "$(git status --porcelain)" ]] || fail "commit or discard the changes in the working tree first"

git fetch --quiet --tags origin main
head="$(git rev-parse HEAD)"
remote="$(git rev-parse origin/main)"
[[ "$head" == "$remote" ]] || fail "local main is at ${head:0:12} and origin/main at ${remote:0:12}; pull or push first"

existing="$(git tag --points-at HEAD --list 'site-*')"
[[ -z "$existing" ]] || fail "this commit is already released as $existing"

base="site-$(date -u +%Y.%m.%d)"
tag="$base"
count=1
while git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; do
  count=$((count + 1))
  tag="$base.$count"
done

previous="$(git describe --tags --abbrev=0 --match 'site-*' HEAD 2>/dev/null || true)"
printf 'release %s as %s\n' "$(git log -1 --format='%h %s' HEAD)" "$tag"
if [[ -n "$previous" ]]; then
  printf 'site changes since %s:\n' "$previous"
  git log --oneline "$previous..HEAD" -- ../site ../brand || true
fi

if $dry_run; then
  printf 'dry run: no tag created\n'
  exit 0
fi

git tag --annotate "$tag" --message "$tag"
git push origin "refs/tags/$tag"
printf 'pushed %s; the Site release workflow deploys it once the checks pass\n' "$tag"
