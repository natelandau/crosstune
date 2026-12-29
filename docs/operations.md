# Crosstune operations

- Every recipe: `just --list`. A recipe's arguments:
  `just --usage <recipe>`.
- How each deployable reads its settings: `architecture.md`,
  Configuration.
- Deploys, releases, and rollback: `releases.md`.

## Prerequisites

| Tool                                                   | Version                                | Notes                                                                                                    |
| ------------------------------------------------------ | -------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| [uv](https://docs.astral.sh/uv/)                       | any                                    | Installs Python from `.python-version`, the API's dependencies, and the root tooling with the git hooks. |
| [Node.js](https://nodejs.org/)                         | `engines` in `web/package.json`        | Runs the web toolchain.                                                                                  |
| [pnpm](https://pnpm.io/)                               | `packageManager` in `web/package.json` | `corepack enable` installs it.                                                                           |
| [just](https://just.systems)                           | 1.46 or newer                          | The task runner. Recipe options and argument help need 1.46.                                             |
| [Docker](https://docs.docker.com/get-docker/)          | any                                    | Runs Postgres 18, RustFS, and the API's ffmpeg for development and the API tests. Must be running.       |
| [ffmpeg](https://ffmpeg.org/)                          | any                                    | Builds the App Store preview. The API never uses it.                                                     |
| [Xcode](https://developer.apple.com/xcode/)            | 27                                     | Builds and tests the Apple app. Root `lint`, `format`, `test`, and `deadcode` need it.                   |
| [Periphery](https://github.com/peripheryapp/periphery) | 3.8                                    | Finds unused Swift code for `just apple::deadcode`.                                                      |

Also a free [Clerk](https://clerk.com) development instance. From its
dashboard: the Frontend API URL (`https://<slug>.clerk.accounts.dev`) and
the publishable key (`pk_test_...`).

## Set up once

In the main checkout:

1. Start Docker.
2. Run `just dev-setup`. It installs dependencies and the git hooks,
   creates each module's `.env` from its example, and starts Postgres and
   RustFS with their buckets.
3. In `api/.env`, set `CROSSTUNE_CLERK_ISSUER` to the Frontend API URL.
4. In `web/.env`, set `VITE_CLERK_PUBLISHABLE_KEY` to the publishable key.
5. In Xcode > Settings > Locations, set Derived Data to Relative,
   `.build/DerivedData`, so removing a worktree removes its build.
6. Optional: shell completion for recipe and module names. For zsh,
   `just --completions zsh > ~/.zfunc/_just`, with `~/.zfunc` on `fpath`.

Migrations run each time `just dev` starts. Nothing is created by hand.

## Worktrees

When to use each recipe: `CLAUDE.md`, Worktrees.

- `just worktree <branch>`:
  - Adds `.worktrees/<branch>`.
  - Copies every module's `.env`, `apple/Config/Secrets.xcconfig`, and
    `apple/Config/Local.xcconfig` from the main checkout.
  - Runs each module's `setup`, so `just e2e` works there. Not the root
    `uv sync`: the first `uv run` in the worktree makes the root `.venv`.
  - Runs `just api::worktree-db` for its database and bucket, then
    `just api::testdata-accounts` on them.
  - Prunes the databases and Apple builds of removed worktrees.
- A worktree made another way: `just worktree-env`, `just setup`, then
  `just api::worktree-db`.
- One Postgres container for every checkout. Each worktree has its own
  database and bucket, copied from main's by `just api::worktree-db`, so
  one branch's migrations never reach another.
  `just api::worktree-db-reset` takes a fresh copy and resets the dev
  accounts on it.
- `just worktree-remove <branch>` deletes the worktree's database,
  bucket, and builds. It deletes the branch once `main` or `origin/main`
  holds its work, squash merges included.

## Run

- Start at `localhost:4321`. Sign in leads to the app on 5173. The API
  answers `{"status":"ok"}` at `localhost:8000/healthz`.
- `just api::testdata <account>` seeds a local account and sets its
  billing state. Needs `CROSSTUNE_TESTDATA_ENABLED=true` in `api/.env`.
- `just api::testdata-accounts` resets the shared dev accounts. Also needs
  `CROSSTUNE_TESTDATA_EMAIL_DOMAIN`. A device shows an account's one-time
  notices again only after it signs out.
- Browsers reach RustFS through the dev server's `/storage` proxy. The
  RustFS console: `localhost:9001`, `crosstune` / `crosstune-local-secret`.
- The API's recipes, `just dev` included, put `scripts/media-tools.sh`
  first on `PATH`. It runs ffmpeg and ffprobe inside the API image's
  `media` stage, so local runs, CI, and production use one ffmpeg build.
- An API start sweeps the local bucket: it deletes every object with no
  user, recording, or scan row.
- `just dev-down` keeps the Postgres and RustFS volumes.
  `docker compose down -v` deletes them.

### Apple app

- Recordings need `just dev`. The local API signs recording URLs as
  `/storage/...`, which go through the web dev server's proxy on 5173.
- A device build reaches the Mac through Tailscale Serve:
  1. Run `just dev`, then `tailscale serve 5173`.
  2. In `web/.env`, add `.ts.net` to `LOCAL_ALLOWED_HOSTS`.
  3. Delete `apple/Config/Local.xcconfig`, then run `just apple::setup`.
     It writes the device origins only when the file is missing, and only
     while Tailscale runs.
- `just apple::run` installs one copy that every worktree shares. It
  waits while another worktree holds the copy.
  `just apple::status` names the holder.
- `just apple::shots` needs the screen unlocked, and Screen Recording and
  Accessibility for the app that hosts Peekaboo's daemon, not the
  terminal. `peekaboo bridge status` names that app and shows its grants.

### Apple builds

- An `xcodebuild` that no recipe covers: from `apple/`, run
  `scripts/xcodebuild.sh`, which shares the Swift packages, with
  `-derivedDataPath .build/DerivedData`. Never a folder of its own.
  Nothing deletes a one-off folder, and each holds gigabytes.
- `just apple::prune-builds` deletes the builds of every checkout that no
  build tool uses. Run it when the disk is low.
- A one-off `xcodebuild` test build passes `-enableCodeCoverage NO`. With
  coverage on, the Swift compiler crashes on `isolated deinit`.
- A script that uses a build after `xcodebuild` exits sources
  `apple/scripts/in-use.sh`, so a prune cannot delete the build under it.

### Drive a running app

Peekaboo for the Mac app, Maestro for the iOS simulators. `peekaboo learn`
and `maestro --help` list their commands. Never take focus from the
developer: `CLAUDE.md`, Apple app.

- Peekaboo (v4): target the app with `--pid`, from
  `pgrep -f "Crosstune Dev.app"`.
  - Read: `peekaboo see --pid <pid>`. `--tree` gives the accessibility
    tree.
  - The window opens minimized after `just apple::run`, and `see` refuses
    to capture a minimized window. Read its tree with
    `peekaboo see --pid <pid> --window-id <id> --tree --no-screenshot`,
    with `<id>` from `peekaboo window list --pid <pid> --json`.
  - Act: `set-value`, `menu`, or a state-only `action` such as
    `AXIncrement`, with `--input-strategy actionOnly`. `AXPress` and
    `AXShowMenu` need `--foreground`, so no check presses a button. To see
    another state, start the app in it, such as with a temporary change to
    a `@State` default, and undo the change after.
  - Wait: `verify`.
  - Screenshot behind other windows:
    `peekaboo see --pid <pid> --no-elements --path <file>`.
- Maestro: `--udid`, from `xcrun simctl list devices booted`, and
  `--test-output-dir` set to a folder the check reads. Without it,
  screenshots go to Maestro's folder in the home folder.
- Before a tap near a Record button, read the accessibility tree and
  tap by ID. Stop an unplanned recording at once. Make no recording the
  plan does not call for, and never open or play an earlier recording.

## Review shots

`just shots [--platform P] NAME...` captures the branch and its merge
base with main on each platform that the branch changed, or on
`--platform`. It writes a page of the shots that differ to
`.cache/shots/review/`.

- A name is a `SampleScreen` case. A screen with no case cannot be
  captured, so a new Apple screen needs one.
- The base runs in `.worktrees/shots-base`, a detached checkout that the
  script owns and resets on each run. Never work in it.
- A new `SampleScreen` case or capture stops anything that moves on its
  own, such as a playing recording or a spinner, at a fixed point before
  the shot. Two runs on one commit give the same pixels, or every review
  shows noise.

## Test

### What a test checks

Every platform: web, site, and Apple.

- A test checks behavior: what a person sees and can do, what is stored
  or sent, and the accessibility minimums (touch target, focus,
  contrast, reduced motion, text size, no sideways scrolling, text that
  wraps instead of being cut). An accessibility test checks a minimum
  that any design must meet, never an exact value.
- Never a test of how the UI looks: a font, color, size, spacing,
  radius, duration, alignment, position, which layout a view uses, a
  class name, or a label. A layout or style change fails no test.
  Screenshots and review check how things look.
- Never a test that restates code: a constant's value, a copy string,
  or source text that repeats the implementation. A source scan that
  enforces a design-token or shared-control rule is the one exception.
- Never read a drawn view's pixels or text with text recognition. The
  CI runner cannot run it, and the large text checks find cut-off text.
- A test's name says the behavior it checks, not a value.

### Gate cache

A lint or test recipe that runs long enough for a skip to save time runs
through [gate-cache](https://github.com/natelandau/gate-cache). It records a pass
against the files under the gate's paths, or the whole tree for a gate
with none, committed or not, ignored files left out. A second run on the
same content skips.
Hooks, people, and agents share the passes, in every worktree. Off when
`CI` is set.

- A pass on uncommitted work also covers its commit.
- `just gate status`: what passed and failed, with no run.
- After a change to an input that no gate is keyed on:
  `GATE_CACHE_DISABLE=1 just <recipe>` once, then add that input to the
  gate with `--path`, `--file`, or `--tool`.
- Never `just gate clear` unless the owner asks. It deletes every pass in
  every worktree.
- A recipe run with arguments always runs and records nothing.
- Adding or changing a gate: `just gate --skill`, then the usage comment
  in `scripts/gate-cache.sh` (`--argc`, `--path`, `--file`, `--tool`,
  `--junit`).
- A gated recipe runs through `{{ gate }}` under a name that no other
  gate uses.
- The API test gate runs first, alone: it uses every core, and its
  tests with time limits fail on a loaded machine. Every other pre-push
  test gate shares one prek `priority`, so those run at the same time. A
  new pre-push test gate joins them. A hook that writes files never does.
- A gate's `--path` list starts from its module's `{{ paths }}` and adds
  every config, lockfile, fixture, or contract it reads outside it. A
  missing path hides a real failure, so add a path you are unsure of. No
  `--path` only when the command reads every file. A moved or renamed
  path: update every list that names it.
- A gate's `--path` list leaves out files its command never reads, so an
  edit to one never reruns it. README.md and CLAUDE.md:
  `notes_exclusion_paths` in `scripts/settings.just`, which every
  module's `{{ paths }}` includes. A gate whose command reads them drops
  it.
- A gate's result depends only on what gate-cache keys it on. A gate
  that needs a service builds that service's state from the tree on each
  run, as `api-test` creates and migrates its own databases.

### End-to-end suite

- `just e2e` starts Postgres, its own API on :8001, and its own preview
  server against its own `crosstune_e2e` database. It signs in against
  the shared Clerk development instance and spends its usage limits.
- Needs no `just dev`, and runs beside it: its ports, database, and
  bucket are its own.
- Needs `CLERK_SECRET_KEY` and `E2E_CLERK_USER_EMAILS` in `web/.env`, and
  the same development key as `CROSSTUNE_CLERK_SECRET_KEY` in `api/.env`.
- One worker per address in `E2E_CLERK_USER_EMAILS`, each signed in as its
  own user, so workers never share data.
- A spec that deletes or changes the account makes its own user with
  `createThrowawayUser` and removes it with `removeClerkUser`
  (`web/e2e/helpers.ts`).
- The recording specs run only here.
- To keep the database after a failure: `just api::run-e2e`, then
  `just web::e2e` in a second terminal. `just api::e2e-db-reset` empties
  it.

### API tests

- `just api::test` leaves out tests marked `slow`; `just api::test-all`
  runs them, as CI does. Mark a test `slow` when it
  alone runs far longer than its neighbors, such as hours of audio or a
  Hypothesis search over sync scenarios.

### Web tests

Browser tests share a slow CI runner. A race that a fast Mac never loses
fails there at random.

- An assertion on anything still settling retries:
  `expect.element(locator)` or `expect.poll(() => value)`.
- A plain `expect` only for a value that cannot change any more: a pure
  function's result, or a mock call's arguments after a poll saw the call.
- `expect.poll` stops after 1 s by default. To wait for an element to
  appear: `expect.element`, which waits for the full test timeout.
- Under fake timers:
  - A poll advances the clock by its interval on each miss, so it can
    fire a timer the test holds. Poll with `pollStill` and `elementStill`
    from `web/src/test/stillPoll.ts`.
  - A browser action such as `fill` or `click` advances the clock while it
    runs. Type with `fillStill` from the same file. Another action that
    must not move the clock gets a still helper there.
  - Spy on a timer only before `vi.useFakeTimers()`, or call
    `vi.restoreAllMocks()` before `vi.useRealTimers()`. Otherwise the
    config mock restore puts the fake timer back for the next test.
- Behavior driven by elapsed time or animation frames takes its clock or
  frame source as an input, or the test uses fake timers. No assertion
  depends on how many frames a runner draws.
- A test passes alone and in any order.
  - It awaits every write it starts.
  - It leaves no timer, listener, overlay, or module-level state.
  - A test database comes from `openTestDb()`, which deletes it after the
    tree unmounts. Never delete it in an `afterEach`, which runs while the
    tree is still mounted.
  - A hover test moves the pointer to its target and never relies on
    where an earlier test left it.
- A stress recipe, such as `just web::stress`, runs only to reproduce or
  fix a flaky test. Arguments: `just --usage web::stress`.
- Never raise a timeout or add a retry to make a test pass. CI reruns a
  failed browser or Playwright test, and a test that passes only on a
  rerun leaves the job green. The `Web` job summary and the `E2E`
  `playwright-report` artifact name it. A named test is a bug to fix.

### Swift tests

- Write `#expect(x == false)`, not `#expect(!x)`. Swift Testing 6.4
  reports the wrong values when a negated expectation fails.

## CI

- `API`, `Web`, `Site`, `Analytics`, and `Scripts` start on every PR and
  skip the jobs for what the PR does not change, so they can be required
  checks. Each filter names only what that module's checks read.
- A module's inputs are listed once, in `AREAS` in
  `scripts/tests/test_change_filters.py`. Its tests fail when a
  workflow's `paths`, its `changes` regex, or the pre-push test hook
  differs from that list.
- `Repo` runs the repo-wide hooks (`just lint-repo`) on every PR, with no
  filter. Its zizmor runs offline.
- `Actions audit` runs zizmor's online audits (`just audit-actions`) on a
  change under `.github/`, and weekly for advisories.
- A check that can fail for a reason the PR did not cause, such as a slow
  runner, a shared service, or a new advisory, is not required.
- A GitHub token goes only on the step that needs it. Never on
  `just lint-repo`, which runs every hook.
- Every third-party action: `owner/action@<commit hash>  # vX.Y.Z`. The
  version comment comes first so Dependabot updates it. A zizmor ignore
  goes on another line of the step: zizmor reads one only at the start of
  a comment.
- A job that holds deploy or signing secrets, and every action it calls,
  installs packages with `ignore-scripts`, so no dependency's install
  script runs beside the secrets.
- An API test that uses RustFS skips locally when RustFS is down. In CI it
  always runs, and fails without RustFS.

## Recipes and tooling

- A recipe goes in its module's justfile, with a `[group(...)]` that
  matches its neighbors. A root aggregate calls every module.
- Operator commands that read or change accounts go in the `ops` module
  (`api/ops.just`), never in `api`.
- A recipe body is a few lines. Anything longer is a script that the
  recipe calls:
  - A decision worth a test, such as parsing, choosing, or comparing:
    Python in `scripts/` or `apple/scripts/`, tested in their `tests/`
    folders, with no dependency outside the root tooling project.
    `just scripts::lint` and `just scripts::test` cover both.
  - Commands in order, with waits, retries, and cleanup: a bash script.
- A Python package goes in `api/pyproject.toml` only when the API or its
  tests import it, so the API image carries no tooling. Everything else
  goes in the root `pyproject.toml`. Run root tools with `uv run` from
  the root, or `uv run --project ..` from a module.
- Favicon and PWA icons are built from `brand/` by `just web::icons`.
  Never hand-edit them.

## Commit

- Conventional commits. Every `cz` command runs from the root, where
  `.cz.toml` is.
- A model change: `just api::makemigrations "message"`, read the file,
  then `just api::migrate`.
- An API change: `just contract` makes the OpenAPI file and every
  generated client and vocabulary copy again.
  Then `just api::breaking`, which CI also runs.
- A validated value or length:
  1. Edit `api/src/crosstune/vocabulary.py`.
  2. Write the migration for its check constraint or column.
  3. Run `just contract`.
  4. Give a new value its label in each client: `web/src/constants.ts`
     and `apple/CrosstuneKit/Sources/CrosstuneVocabulary/Labels.swift`.
- Squash merges only. The PR title and body become the commit message, so
  a breaking change needs `!` in the PR title and a `BREAKING CHANGE:`
  paragraph in the PR body. The footers of the branch commits are lost.

## Dependencies

- `just update` upgrades the uv, pnpm, and Swift packages and the hook
  versions. It leaves the Docker images in `api/Dockerfile`,
  `compose.yml`, and `api/justfile` and the GitHub Actions versions as
  they are. Dependabot does not see the `api/justfile` image.
- A full update: `just update`, then raise those images and actions by
  hand or merge their Dependabot PRs. An image pinned by digest takes the
  digest of its new tag, also when the tag stays the same.
- `just update` keeps each Swift package inside its `Package.swift` range
  and each uv package inside its `pyproject.toml` range. A full update
  also compares both with the newest releases and the open Dependabot PRs.
  Report each major version left behind.
- Dependabot's schedule and cooldown: `.github/dependabot.yml`.
  - Decline one update in a grouped PR: comment
    `@dependabot ignore <dependency>`. Closing a grouped PR declines all
    of it.
  - Run it off schedule: "Insights", "Dependency graph", "Dependabot",
    then "Check for updates" beside a manifest.
  - Build an open PR again against the newest releases:
    `@dependabot recreate`.
  - A change to `.github/dependabot.yml` closes every grouped PR that the
    old config made. Merge the open ones first.
- A pnpm version change in `web/package.json` or `site/package.json`,
  Dependabot's `packageManager` PRs included, changes `PNPM_VERSION` in
  that Worker's build variables in the same change. The Worker reads Node
  from the module's `.node-version`.
- After a change to the Apple packages: `just apple::acknowledgements`,
  and commit the list with it.
- Code, a font, or icons that reach the browser outside the module list
  (CSS, build-time drawing, inside another package's file): add an entry
  to `web/licenses/webLicenses.ts` or `site/licenses.ts`.
- After an update of `@revenuecat/purchases-js`: compare its imports with
  its entries there.

## App Store captures

Store screenshots and the App Preview come from XCTest recordings over one
fixture, `apple/Marketing/catalog.json`. The site uses no captures.

- A capture name is a test method without its `test` prefix. A run
  replaces every earlier capture, so run all of a set in one call.
- A run that needs the iPhone Duo folded or unfolded waits for a person
  to do it in DeviceHub.
- Order: `just apple::capture-test`, then `just apple::capture-mac`, then
  `just apple::store-frames` and `just apple::store-preview`.
  `capture-test` empties the folder that the Mac stills go in.
  `capture-mac` needs the screen unlocked.
- `store-frames` draws HTML in Google Chrome with the site's font, so it
  needs Chrome and `just setup`. `store-preview` needs ffmpeg.
- Never sign a capture simulator in to an Apple Account: a system alert
  would cover the capture. Location stays refused, so a recording never
  opens on the location note.
