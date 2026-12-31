# Crosstune releases

How changes reach development and production, how to release, and how to
roll back. Setup, tests, and CI: `operations.md`.

## Delivery

- A merge to `main` deploys only development. A `v*` tag releases the
  API, the web client, and the Apple app. A `site-*` tag releases the
  site.
- Never push to `production` or `site-production` by hand. The hosts
  deploy whatever those branches hold, and the release workflows are the
  only gate.
- Test mail and billing on development, never against a `pr-<n>` API: it
  holds no keys for them.

## Release

Only when the owner asks for a release. In the main checkout, on `main`
with a clean tree:

```bash
git switch main && git pull
just bump
git push --follow-tags origin main
```

- `just apple::testflight <tag>` builds the tag, not the working tree,
  and only once `production` holds it. A second upload of the same tag
  needs a higher `--attempt`. Needs the App Store Connect key (`ASC_*`)
  and Sentry variables in `apple/.env`, `POSTHOG_PROJECT_TOKEN` and
  `SENTRY_DSN` in `apple/Config/Secrets.xcconfig`, `sentry-cli`, and `gh`
  signed in.
- A release reaches the App Store only when the owner submits its
  TestFlight build for review. It cannot be rolled back: a fix is a new
  build with its own review.

### Site release

Only when the owner asks. In the main checkout, on `main`:

```bash
just site::release
```

- Site copy about an app feature: merge it any time, and release the site
  after the app release that ships the feature.

### A change to a synced row's shape

The API and the web client deploy within minutes of each other, in either
order. App Store builds arrive days later, and old builds run until each
musician updates. The API refuses a push with an unknown or missing
required field, and that edit is lost. A shape change goes out in stages:

1. An API release that accepts both shapes.
2. The clients that send the new shape, through App Store review.
3. `CROSSTUNE_APPLE_MIN_VERSION` raised past every Apple build that sends
   the old shape (`sync.md`, Supported client versions).
4. An API release that drops the old shape.

- A migration that renames or drops a table or column makes sync fail
  from the pre-deploy migration until the new API is live. No edit is
  lost.
- A value added to a validated vocabulary is recognized by the clients in
  one release and offered in a later one: on the web once the API that
  accepts it is live, on Apple once `CROSSTUNE_APPLE_MIN_VERSION` is past
  the first build that recognizes it.
- Local database changes: `sync.md`, Local database.

### Rollback

- One host: deploy an earlier build again from its dashboard. The next
  release replaces it.
- The API and the web client together, or the site: Actions tab, the
  `Release` or `Site release` workflow, "Run workflow", the older tag
  under "Use workflow from".
- Roll forward, never back, past:
  - An API release that accepts a new shape. The API would refuse pushes
    from App Store builds that send it, and those edits are lost.
  - A web release that changed the local database. A browser that ran it
    cannot open its data until a roll-forward.
- A rollback across a migration fails the pre-deploy command. Roll
  forward, or downgrade the schema first.

## Smoke check

After a deploy, from the root, with no credentials:

```bash
just smoke https://api.<domain> https://my.<domain> https://<domain>
```

For a pull request, give it the PR's Railway hostname and preview URLs.

By hand on a phone, for what the script cannot check:

1. Open `https://my.<domain>` and sign in.
2. Add a tune and paste a YouTube link.
3. Install the app to the home screen.
4. Turn on airplane mode and edit the tune.
5. Turn off airplane mode.
6. Confirm the edit synced: Settings shows the last sync time.
