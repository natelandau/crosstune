# Crosstune operations

- Every recipe: `just --list`. A recipe's arguments:
  `just --usage <recipe>`.
- How each deployable reads its settings: its module's `.env.example`.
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
2. Run `just dev-setup`.
3. In `api/.env`, set `CROSSTUNE_CLERK_ISSUER` to the Frontend API URL.
4. In `web/.env`, set `VITE_CLERK_PUBLISHABLE_KEY` to the publishable key.
5. In Xcode > Settings > Locations, set Derived Data to Relative,
   `.build/DerivedData`, so removing a worktree removes its build.
6. Optional: shell completion for recipe and module names. For zsh,
   `just --completions zsh > ~/.zfunc/_just`, with `~/.zfunc` on `fpath`.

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

- `just api::testdata <account>` seeds a local account and sets its
  billing state. Needs `CROSSTUNE_TESTDATA_ENABLED=true` in `api/.env`.
- After `just api::testdata-accounts`, sign the device out and in: only
  then does it show the account's one-time notices again.
- The API's recipes, `just dev` included, put `scripts/media-tools.sh`
  first on `PATH`. It runs ffmpeg and ffprobe inside the API image's
  `media` stage, so local runs, CI, and production use one ffmpeg build.

### Apple app

- Recordings in a local build need `just dev`, not the API alone: their
  files go through the web dev server.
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
  - Screenshot behind other windows:
    `peekaboo see --pid <pid> --no-elements --path <file>`.
- Maestro: the `--udid` value comes from
  `xcrun simctl list devices booted`. Set `--test-output-dir` to a folder
  the check reads, or screenshots go to Maestro's folder in the home
  folder.
- Before a tap near a Record button, read the accessibility tree and
  tap by ID. Stop an unplanned recording at once. Make no recording the
  plan does not call for, and never open or play an earlier recording.

## Review shots

- Every new Apple screen gets a `SampleScreen` case. `just shots` cannot
  capture a screen without one.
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
- Never a test that restates code: a constant's value or a copy string. A
  test reads source text only to enforce a rule that every file must
  follow, such as a design token, a shared control, or a module boundary.
- Never read a drawn view's pixels or text with text recognition. The
  CI runner cannot run it, and the large text checks find cut-off text.
- A test's name says the behavior it checks, not a value.

### Gate cache

- After a change to an input that no gate is keyed on:
  `GATE_CACHE_DISABLE=1 just <recipe>` once, then add that input to the
  gate with `--path`, `--file`, or `--tool`.
- Never `just gate clear` unless the owner asks. It deletes every pass in
  every worktree.
- Before you add or change a gate: `just gate --skill`. A gated recipe
  runs through `{{ gate }}` under a name that no other gate uses. Its
  options: the usage comment in `scripts/gate-cache.sh`.
- A gate's `--path` list names every file its command reads, in its
  module or outside it, and no file it never reads. Unsure: add the path,
  because a missing one hides a real failure. A moved or renamed path:
  update every list that names it.
- A gate's result depends only on what gate-cache keys it on. A gate
  that needs a service builds that service's state from the tree on each
  run, as `api-test` creates and migrates its own databases.

### End-to-end suite

- A spec that deletes or changes the account makes its own user with
  `createThrowawayUser` and removes it with `removeClerkUser`
  (`web/e2e/helpers.ts`).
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

- An assertion on anything still settling retries: `expect.element` for
  an element, `expect.poll` for another value. `expect.poll` gives up
  sooner, so never use it to wait for an element. A plain `expect` only
  for a value that cannot change any more.
- Under fake timers:
  - Where the clock must not move, poll, type, and click only through the
    helpers in `web/src/test/stillPoll.ts`. Every poll and browser action
    advances the fake clock. An action with no helper gets one there.
  - Spy on a timer only before `vi.useFakeTimers()`, or call
    `vi.restoreAllMocks()` before `vi.useRealTimers()`. Otherwise the
    config mock restore puts the fake timer back for the next test.
- Behavior driven by elapsed time or animation frames takes its clock or
  frame source as an input, or the test uses fake timers. No assertion
  depends on how many frames a runner draws.
- A test passes alone and in any order. It awaits every write it starts,
  and leaves no timer, listener, overlay, database, or module-level
  state. For a fresh database: `openTestDb()`, never a delete in an
  `afterEach`.
- A stress recipe, such as `just web::stress`, runs only to reproduce or
  fix a flaky test. Arguments: `just --usage web::stress`.
- Never raise a timeout or add a retry to make a test pass. A test that
  passes only on a CI rerun is a bug to fix, though the job is green. The
  `Web` job summary and the `E2E` `playwright-report` artifact name it.

### Swift tests

- Write `#expect(x == false)`, not `#expect(!x)`. Swift Testing 6.4
  reports the wrong values when a negated expectation fails.

## CI

- A check that can fail for a reason the PR did not cause, such as a slow
  runner, a shared service, or a new advisory, is not required.
- A GitHub token goes only on the step that needs it. Never on
  `just lint-repo`, which runs every hook.
- On a third-party action's line, the only comment is its version, which
  Dependabot updates. A zizmor ignore goes on another line of the step:
  zizmor reads one only at the start of a comment.
- A job that holds deploy or signing secrets, and every action it calls,
  installs packages with `ignore-scripts`, so no dependency's install
  script runs beside the secrets.

## Recipes and tooling

- A recipe goes in its module's justfile, with a `[group(...)]` that
  matches its neighbors. A root aggregate calls every module that has the
  recipe.
- A command that reads or changes real people's accounts goes in the
  `ops` module (`api/ops.just`), never in `api`.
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

- A changed value in `api/src/crosstune/vocabulary.py`: write the
  migration for its check constraint by hand. `just api::makemigrations`
  does not see that change.
- Squash merges only. The PR title and body become the commit message, so
  a breaking change needs `!` in the PR title and a `BREAKING CHANGE:`
  paragraph in the PR body. The footers of the branch commits are lost.

## Dependencies

- A full update is `just update` plus what it leaves: the GitHub Actions,
  the Docker images in `api/Dockerfile`, `compose.yml`, and
  `api/justfile`, and any Swift or uv release outside its declared range.
  Raise the images and actions by hand or merge their Dependabot PRs.
  Dependabot does not see the `api/justfile` image. An image pinned by
  digest takes the digest of its new tag, also when the tag stays the
  same. Report each major version left behind.
- Never change the pnpm version in `web/package.json` or
  `site/package.json` without the owner's yes, Dependabot's
  `packageManager` PRs included: the hosted build needs a change at the
  same time.
- Code, a font, or icons that reach the browser outside the module list
  (CSS, build-time drawing, inside another package's file): add an entry
  to `web/licenses/webLicenses.ts` or `site/licenses.ts`.

## App Store captures

- Order: `just apple::capture-test`, `just apple::capture-mac`, then
  `just apple::store-frames` and `just apple::store-preview`.
  `capture-test` deletes every earlier capture, the Mac stills included,
  so run all of a set in one call.
