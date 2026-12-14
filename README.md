# Crosstune

A tune catalog, recorder, and practice app for musicians who learn by
ear. `docs/product.md` says what it is and why. `docs/README.md` indexes every page under `docs/`.

## Layout

- `api/` The FastAPI service. Python, managed by uv.
- `web/` The web client. TypeScript, managed by pnpm.
- `site/` The marketing and legal site. Astro, managed by pnpm.
- `apple/` The iOS and macOS app. Swift, built with Xcode.
- `analytics/` The tracking plan every analytics event follows, with its
  checker and PostHog sync. Python, run through the root uv tooling project.
- `brand/` The CT mark as SVG, in both colorways. The web icons are
  generated from it.
- `fixtures/` Shared test cases for every rule that more than one of the
  API, the web client, and the Apple app implement.
- `scripts/` Developer tooling scripts that the recipes call.
- `docs/` The pages that hold what the code cannot say.

## Working on it

`docs/operations.md` covers setup, running, testing, and committing.
`docs/releases.md` covers releasing. The short version:

```bash
just dev-setup   # once
just dev         # Postgres, migrations, the API on 8000, the web client on 5173, the site on 4321
just test        # the unit and integration suites, without the slow API tests
just --list      # everything else
```

The API runs on Railway, Postgres on Neon, the web client and the site on
Cloudflare Workers, sign-in on Clerk, and errors go to Sentry.
`docs/architecture.md` says how they fit together.
