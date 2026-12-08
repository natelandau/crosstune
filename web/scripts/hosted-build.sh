#!/usr/bin/env bash
# Build command for Workers Builds. One Worker serves every branch, so the build
# picks the Clerk instance and the Sentry environment from the branch it is on.
# `production` is the release branch that the Release workflow moves to each
# version tag; every other branch, `main` included, is a preview.
set -euo pipefail

branch="${WORKERS_CI_BRANCH:?WORKERS_CI_BRANCH is not set; this script runs under Workers Builds}"

# Workers Builds builds every branch and has no way to exclude one. A dependency update
# must not run its code with the build token, so a Dependabot branch builds nothing and
# scripts/deploy-preview.sh uploads nothing.
if [[ "$branch" == dependabot/* ]]; then
  printf '%s\n' "skipping the Dependabot branch $branch" >&2
  exit 0
fi

if [[ "$branch" == "production" ]]; then
  export VITE_CLERK_PUBLISHABLE_KEY="${CLERK_PUBLISHABLE_KEY_PRODUCTION:?CLERK_PUBLISHABLE_KEY_PRODUCTION is not set}"
  export VITE_SENTRY_ENVIRONMENT=production
  # Only the production build reports usage; previews and development never get a key.
  export VITE_POSTHOG_KEY="${POSTHOG_PROJECT_TOKEN_PRODUCTION:?POSTHOG_PROJECT_TOKEN_PRODUCTION is not set}"
  # Purchasing is optional: an empty value hides it instead of failing the build.
  export VITE_REVENUECAT_WEB_KEY="${REVENUECAT_WEB_KEY_PRODUCTION:-}"
  export VITE_STRIPE_PORTAL_URL="${STRIPE_PORTAL_URL_PRODUCTION:-}"
  # Uploads the build's source maps to Sentry, so a production error shows source lines.
  # Optional, so a missing token never blocks a release; its errors stay minified.
  if [[ -n "${SENTRY_AUTH_TOKEN_WEB:-}" ]]; then
    export SENTRY_AUTH_TOKEN="$SENTRY_AUTH_TOKEN_WEB"
  else
    printf '%s\n' "SENTRY_AUTH_TOKEN_WEB is not set; source maps are not uploaded" >&2
  fi
else
  export VITE_CLERK_PUBLISHABLE_KEY="${CLERK_PUBLISHABLE_KEY_DEVELOPMENT:?CLERK_PUBLISHABLE_KEY_DEVELOPMENT is not set}"
  export VITE_SENTRY_ENVIRONMENT=development
  export VITE_REVENUECAT_WEB_KEY="${REVENUECAT_WEB_KEY_DEVELOPMENT:-}"
  export VITE_STRIPE_PORTAL_URL="${STRIPE_PORTAL_URL_DEVELOPMENT:-}"
fi

exec pnpm build
