#!/usr/bin/env bash
# Creates, reads, and deletes a pull request's Railway preview environment for the Preview
# workflow.
#
# Usage: preview-railway.sh up | hostname | down
#
# Every command needs PR_NAME, RAILWAY_API_TOKEN, RAILWAY_CLI_IMAGE, RAILWAY_PROJECT_ID,
# and RAILWAY_ENVIRONMENT_ID. `up` and `hostname` also need RAILWAY_API_SERVICE_ID, and
# `up` needs NEON_DB_URL, HEAD_REF, STORAGE_ACCESS_KEY_ID_PREVIEW, and
# STORAGE_SECRET_ACCESS_KEY_PREVIEW. `hostname` writes `hostname=<host>` to GITHUB_OUTPUT.
set -euo pipefail

railway() {
  docker run --rm \
    -e RAILWAY_API_TOKEN -e RAILWAY_PROJECT_ID -e RAILWAY_ENVIRONMENT_ID \
    "$RAILWAY_CLI_IMAGE" railway "$@"
}

# Only a confirmed listing may say the environment is absent. An API error read as
# "absent" would make `up` try to create a duplicate and `down` leak the environment
# behind a green job, so the listing retries and then fails.
environment_exists() {
  local environments="" attempt
  for attempt in 1 2 3; do
    if environments="$(railway environment list --json)"; then
      break
    fi
    environments=""
    sleep $((attempt * 10))
  done
  if [[ -z "$environments" ]]; then
    printf '%s\n' "::error::could not list Railway environments, so the state of $PR_NAME is unknown; rerun this workflow"
    exit 1
  fi
  local status=0
  jq -e --arg n "$PR_NAME" '[.. | objects | select(.name? == $n)] | length > 0' \
    <<<"$environments" >/dev/null || status=$?
  # jq -e exits 1 only for a false result; any other failure means the listing was unreadable.
  case "$status" in
    0) return 0 ;;
    1) return 1 ;;
    *)
      printf '%s\n' "::error::could not read the Railway environment list, so the state of $PR_NAME is unknown; rerun this workflow"
      printf '%s\n' "$environments"
      exit 1
      ;;
  esac
}

# The API service's variables in pr-*, as one JSON object. Anything else fails the run,
# because a misread listing would skip the deletes in `up`.
api_variables() {
  local listed
  listed="$(railway variable list --service "$RAILWAY_API_SERVICE_ID" --environment "$PR_NAME" --json)"
  if ! jq -e 'type == "object"' <<<"$listed" >/dev/null; then
    printf '%s\n' "::error::could not read the variables of $PR_NAME; rerun this workflow" >&2
    exit 1
  fi
  printf '%s\n' "$listed"
}

# Railway's built-in PR environments copy the base environment's variables and would
# reuse the development database; the CLI accepts the branch's connection string at
# creation. The existence check, rather than the event type, decides whether to create:
# a cancelled or failed first run must be healed by the next push. Every run also points
# an existing environment at the preview bucket.
up() {
  : "${NEON_DB_URL:?the Neon create step produced no db_url}"
  printf '%s\n' "::add-mask::$NEON_DB_URL"
  # The copy of development brings development's database, bucket, and token, so these
  # always replace them. The API refuses to start on the copied storage values if one is
  # missed. One list feeds both paths, so an existing environment whose first patch
  # failed heals on the next push.
  local api_vars=(
    "CROSSTUNE_DATABASE_URL=$NEON_DB_URL"
    "CROSSTUNE_ENVIRONMENT=$PR_NAME"
    "CROSSTUNE_STORAGE_BUCKET=crosstune-recordings-preview"
    "CROSSTUNE_STORAGE_ACCESS_KEY_ID=$STORAGE_ACCESS_KEY_ID_PREVIEW"
    "CROSSTUNE_STORAGE_SECRET_ACCESS_KEY=$STORAGE_SECRET_ACCESS_KEY_PREVIEW"
    "CROSSTUNE_STORAGE_PREFIX=$PR_NAME/"
  )
  # Pull request code must not hold mail, analytics, or billing keys, so any that the copy
  # brings are deleted. Unset, each feature is off. Clerk stays, because a pr-* API
  # refuses to start without it.
  local dropped_vars=(
    CROSSTUNE_RESEND_API_KEY
    CROSSTUNE_POSTHOG_PROJECT_ID
    CROSSTUNE_POSTHOG_PERSON_DELETE_KEY
    CROSSTUNE_REVENUECAT_PROJECT_ID
    CROSSTUNE_REVENUECAT_SECRET_KEY
    CROSSTUNE_REVENUECAT_WEBHOOK_AUTH
    CROSSTUNE_STRIPE_CANCEL_KEY
  )
  local pair key current
  if environment_exists; then
    printf '%s\n' "Railway environment $PR_NAME already exists"
    # Set only what differs, because every set redeploys the service.
    local changes=()
    current="$(api_variables)"
    for pair in "${api_vars[@]}"; do
      if [[ "$(jq -r --arg k "${pair%%=*}" '.[$k] // ""' <<<"$current")" != "${pair#*=}" ]]; then
        changes+=("$pair")
      fi
    done
    if [[ "${#changes[@]}" -gt 0 ]]; then
      railway variable set "${changes[@]}" --service "$RAILWAY_API_SERVICE_ID" --environment "$PR_NAME"
    fi
  else
    local var_flags=()
    for pair in "${api_vars[@]}"; do
      var_flags+=(--service-config "$RAILWAY_API_SERVICE_ID" "variables.${pair%%=*}.value" "${pair#*=}")
    done
    railway environment new "$PR_NAME" --copy "$RAILWAY_ENVIRONMENT_ID" \
      "${var_flags[@]}" \
      --service-config "$RAILWAY_API_SERVICE_ID" source.branch "$HEAD_REF" \
      --service-config "$RAILWAY_API_SERVICE_ID" deploy.sleepApplication true
    current="$(api_variables)"
  fi
  # Every run checks, so a failed delete heals on the next push.
  while read -r key; do
    railway variable delete "$key" --service "$RAILWAY_API_SERVICE_ID" --environment "$PR_NAME"
  done < <(jq -r '. as $vars | $ARGS.positional[] | select(in($vars))' --args "${dropped_vars[@]}" <<<"$current")
}

# The first domain the API service has in pr-*, or nothing. The raw CLI output goes to
# `listed`, so a failed read shows what the CLI said.
list_hostname() {
  local first_domain='[.. | objects | select(has("domain")) | .domain] | first // empty'
  listed="$(railway domain list --service "$RAILWAY_API_SERVICE_ID" --environment "$PR_NAME" --json 2>&1 || true)"
  hostname="$(jq -r "$first_domain" <<<"$listed" 2>/dev/null || true)"
}

read_hostname() {
  local listed="" hostname="" created="" attempt
  # A just-copied environment gets its service instance a little later. Until then the
  # list is empty and the create answers "ServiceInstance not found", so only that answer
  # retries.
  for attempt in 1 2 3 4 5 6; do
    list_hostname
    [[ -n "$hostname" ]] && break
    created="$(railway domain --service "$RAILWAY_API_SERVICE_ID" --environment "$PR_NAME" --json 2>&1 || true)"
    # The create call's output is not relied on; the list is the source of truth.
    list_hostname
    [[ -n "$hostname" || "$created" != *"ServiceInstance not found"* || "$attempt" -eq 6 ]] && break
    printf '%s\n' "the API service of $PR_NAME is not ready; retrying"
    sleep $((attempt * 10))
  done
  if [[ -z "$hostname" ]]; then
    printf '%s\n' "::error::no Railway domain for $PR_NAME"
    printf '%s\n' "domain list output: $listed"
    printf '%s\n' "domain create output: $created"
    exit 1
  fi
  printf 'hostname=%s\n' "$hostname" >> "$GITHUB_OUTPUT"
}

down() {
  if environment_exists; then
    railway environment delete "$PR_NAME" --yes || {
      printf '%s\n' "::error::could not delete Railway environment $PR_NAME; rerun this workflow"
      exit 1
    }
  else
    printf '%s\n' "no Railway environment named $PR_NAME"
  fi
}

case "${1:-}" in
  up) up ;;
  hostname) read_hostname ;;
  down) down ;;
  *)
    printf '%s\n' "usage: $0 up | hostname | down" >&2
    exit 2
    ;;
esac
