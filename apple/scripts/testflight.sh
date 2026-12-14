#!/usr/bin/env bash
# Usage: testflight.sh TAG [--attempt N] [--dry-run]
# Archives the Apple app at a version tag on this Mac and uploads it to TestFlight, for a
# release whose macOS runners failed. Builds a clean copy of the tag, never the working tree,
# and only once production holds the tag, so testers never get a build ahead of the API it
# calls. Reads the App Store Connect and Sentry settings from the environment or apple/.env,
# and the release values from Config/Secrets.xcconfig.
set -euo pipefail

usage="usage: just apple::testflight TAG [--attempt N] [--dry-run]"
tag=""
attempt=""
dry_run=false
while (($#)); do
  case "$1" in
    --dry-run) dry_run=true ;;
    --attempt)
      [[ "${2:-}" =~ ^[0-9]+$ ]] || { printf 'expected a number after --attempt, got "%s"\n%s\n' "${2:-}" "$usage" >&2; exit 2; }
      attempt="$2"
      shift
      ;;
    -h | --help) printf '%s\n' "$usage"; exit 0 ;;
    v[0-9]*) [[ -z "$tag" ]] || { printf 'expected one tag, got %s and %s\n' "$tag" "$1" >&2; exit 2; }; tag="$1" ;;
    *) printf 'unknown argument %s\n%s\n' "$1" "$usage" >&2; exit 2 ;;
  esac
  shift
done
[[ -n "$tag" ]] || { printf 'expected a version tag such as v1.9.0\n%s\n' "$usage" >&2; exit 2; }

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

cd "$(dirname "$0")/.."
command -v sentry-cli >/dev/null || fail "sentry-cli is not installed"
[[ -s Config/Secrets.xcconfig ]] || fail "Config/Secrets.xcconfig is missing; run just apple::setup and fill it in"

git fetch --quiet origin production "refs/tags/$tag:refs/tags/$tag"
tag_commit="$(git rev-parse "$tag^{commit}")"
production_commit="$(git rev-parse origin/production)"
[[ "$tag_commit" == "$production_commit" ]] ||
  fail "production is at ${production_commit:0:12}, not $tag (${tag_commit:0:12}); run the Release workflow from $tag first"

runs="$(gh run list --workflow release.yml --branch "$tag" --limit 100 --json number)"
build="$(uv run --project .. python scripts/testflight_build.py "$tag" ${attempt:+"$attempt"} <<< "$runs")"
printf 'upload %s (%s) to TestFlight as build %s\n' "$tag" "${tag_commit:0:12}" "$build"
"$dry_run" && exit 0

checkout="$(mktemp -d)"
trap 'rm -rf "$checkout"' EXIT
git -C .. archive "$tag" apple scripts | tar -x -C "$checkout"
cp Config/Secrets.xcconfig "$checkout/apple/Config/Secrets.xcconfig"

# The tag's own recipes run, so the build matches what CI would have made from the tag.
cd "$checkout/apple"
just archive "$build" all
just upload-symbols all
just upload
just check-certificates
