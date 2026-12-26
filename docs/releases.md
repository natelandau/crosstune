# Crosstune releases

How changes reach development and production, how to release, and how to
roll back. Setup, tests, and CI: `operations.md`.

## Delivery

- A merge to `main` deploys development: Railway when `api/` changed, and
  the `main` Worker Preview of the web client when `web/` changed. The
  Railway deploy waits for CI.
- A merge to `main` that changes `site/` updates the site's `main`
  Worker Preview. A pull request that changes `site/` gets its own.
- A `site-*` tag deploys the site to production: Site release, below.
  Version tags never deploy the site.
- A version tag deploys the API and the web client to production. The
  `Release` workflow moves the `production` branch to the tag, and both
  hosts deploy from it. Nothing else writes to `production`. The workflow
  is production's only gate.
- A PR from a branch of this repository that changes `api/` gets its own
  preview environment through the `Preview` workflow. What it runs:
  `architecture.md`, Environments.
  - Any other PR's preview uses the development API.
  - A `pr-<n>` API has no mail, analytics, or billing keys, so those
    features are off. Test them on development.
  - A fork or Dependabot PR gets no preview: its run has no Actions
    secrets.
  - Every push to the PR resets its Neon branch, and preview data is lost.
  - Closing the PR deletes its environment. If the cleanup fails, run
    `Preview` from the Actions tab with the PR number. The preview
    bucket's lifecycle rule deletes what remains.
- An idle Railway environment shows the API as sleeping after a few
  minutes. If it never does, something holds outbound traffic open: a
  connection, a timer, or telemetry. `railway logs --network` shows the
  connections.

## Release

Only when the owner asks for a release. In the main checkout, the one
exception to the worktree rule, on `main` with a clean tree:

```bash
git switch main && git pull
just bump
git push --follow-tags origin main
```

- `just bump` picks the increment from the commits, writes the version
  everywhere it is, updates `CHANGELOG.md`, commits, and tags
  `v<version>`. `just bump --dry-run` shows the plan.
- Bump on `main` only. A tag on a PR branch points at a commit that the
  squash merge never puts on `main`, and the workflow refuses it.
- The tag push runs `Repo`, `API`, and `Web` on the tagged commit, then
  force-pushes `production`.
- The Apple app builds only when `apple/` changed since the commit
  `production` points at. When it builds, an `Apple` check or "Archive
  the Apple app" job that fails stops the whole release.
- After `production` moves, "Upload to TestFlight" uploads the archives,
  built as `<run number>.<attempt>`.
- An Apple job that never gets a macOS runner holds only TestFlight,
  never `production`. To upload the app after that:
  - "Re-run failed jobs" on the release run.
  - Or from a Mac: `just apple::testflight <tag>`.
- A failed upload does not undo production.
  - Run both "Archive the Apple app" jobs again, which raises the
    attempt. A second run of the upload alone sends the same build number,
    and App Store Connect refuses it.
  - Or from a Mac: `just apple::testflight <tag>`.
- `just apple::testflight <tag>` builds the tag, not the working tree,
  and only once `production` holds it. A second upload of the same tag
  needs a higher `--attempt`. Needs the App Store Connect key (`ASC_*`)
  and Sentry variables in `apple/.env`, `POSTHOG_PROJECT_TOKEN` and
  `SENTRY_DSN` in `apple/Config/Secrets.xcconfig`, `sentry-cli`, and `gh`
  signed in.
- The App Store gets a release only when you submit its TestFlight build
  for review. The App Store version equals the build's
  `MARKETING_VERSION`. An App Store release cannot be rolled back. A fix
  is a new build, after its own review.
- A home-screen install keeps the icon it was installed with. A release
  that changes the app icon says in its notes that home-screen installs
  keep the old icon until reinstalled.

### Site release

Only when the owner asks. In the main checkout, on `main`, clean and
matching `origin/main`:

```bash
just site::release
```

- Tags `main` as `site-YYYY.MM.DD` (UTC), `.2` and up for a second
  release that day, and pushes the tag. `--dry-run` shows the tag and the
  site commits since the last one.
- The tag push runs `Site` on the tagged commit, then the `Site release`
  workflow force-pushes `site-production`. Workers Builds deploys the
  site's production from that branch. Nothing else writes to it.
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

- A migration that renames or drops a table or column breaks the running
  API between the pre-deploy migration and the new API's healthcheck.
  Every pull fails in that window. A push fails when its rows, or their
  parents, are in the changed table. No edit is lost, but a transcode
  claimed in that window spends a retry.
- A value added to a validated vocabulary is recognized by the clients in
  one release and offered in a later one: on the web once the API that
  accepts it is live, on Apple once `CROSSTUNE_APPLE_MIN_VERSION` is past
  the first build that recognizes it.
- Local database changes: `sync.md`, Local database.

### Rollback

- One host: deploy an earlier build again from its dashboard.
- The site: Actions tab, `Site release` workflow, "Run workflow", the
  older `site-*` tag under "Use workflow from". Or roll back on the
  `crosstune-site` Worker's Deployments tab, which the next site release
  replaces.
- Both hosts: Actions tab, `Release` workflow, "Run workflow", the older
  tag under "Use workflow from". The Apple app builds and goes to
  TestFlight only when "Build the Apple app" is checked. App Store
  installs keep their build.
- GitHub refuses to move a production branch to a tag whose workflow
  files match no branch. Before the rollback run, push the tag to
  `release-candidate`, or `site-release-candidate` for the site:
  `git push --force origin '<tag>^{}:refs/heads/release-candidate'`.
  Delete the branch after the run if it is still there.
- Roll forward, never back, past:
  - An API release that accepts a new shape. The API would refuse pushes
    from App Store builds that send it, and those edits are lost.
  - A release that changed a local database. Every device refuses to
    open it until it updates.
- A web rollback across a local database change leaves the web app asking
  to reload until a roll-forward.
- A rollback across a migration fails the pre-deploy command. Roll
  forward, or downgrade the schema first.

## Smoke check

After a deploy, from the root, with no credentials:

```bash
just smoke https://api.<domain> https://my.<domain> https://<domain>
```

The `Smoke` workflow runs the same script. Blank inputs use the
`*_ORIGIN_PRODUCTION` Actions variables. For a pull request, give it the
PR's Railway hostname and preview URLs.

By hand on a phone, for what the script cannot check:

1. Open `https://my.<domain>` and sign in.
2. Add a tune and paste a YouTube link.
3. Install the app to the home screen.
4. Turn on airplane mode and edit the tune.
5. Turn off airplane mode.
6. Confirm the edit synced: Settings shows the last sync time.
