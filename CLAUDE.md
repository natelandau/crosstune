# Crosstune

Rules for every session in this repository. Procedures for one kind of
task live in the pages under "Read by task".

## Read by task

| Task                                                                        | Read                                                           |
| --------------------------------------------------------------------------- | -------------------------------------------------------------- |
| Any design or implementation work                                           | `docs/product.md`                                              |
| The stack, the API, the client's data layers, sign-in, links, or recordings | `docs/architecture.md`                                         |
| Sync, the local database, or a change to a synced row's shape               | `docs/architecture.md`, then `docs/sync.md`                    |
| A screen, row, form, gesture, or label, on any platform                     | `docs/design.md`                                               |
| A Mac screen, row, control, or window                                       | `docs/design.md`, then `docs/design-macos.md`                  |
| An iPhone screen, or an iPad screen in a compact window                     | `docs/design.md`, then `docs/design-ios.md`                    |
| An iPad screen at regular width                                             | `docs/design.md`, `docs/design-ios.md`, `docs/design-ipad.md`  |
| A web screen, row, control, or sheet                                        | `docs/design.md`, then `docs/design-web.md`                    |
| A new or changed design rule                                                | `docs/design.md`, "Writing these pages": which page it goes in |
| Setup, worktrees, recipes, Apple builds, a running app, tests, CI           | `docs/operations.md`                                           |
| Writing or changing any test                                                | `docs/operations.md`, What a test checks                       |
| Writing or fixing a web test                                                | `docs/operations.md`, Web tests                                |
| Releases, deploys, rollback                                                 | `docs/releases.md`                                             |
| Analytics events                                                            | `docs/analytics.md`                                            |
| The site, `site/`                                                           | `site/CLAUDE.md`                                               |

## Public repository

Everything committed is public: code, docs, comments, commit messages,
and pull requests. Never commit:

- Feature specs, plans, or design records.
- Host settings, credentials, or account details.
- A command an operator runs against production, such as a grant of a
  comp.
- Anything else that is not for the public.

## Documentation

Docs are guidance for a future session that builds something new: the
rules every new screen or module must follow. Never a record of what was
decided or built. The code is the source of truth. A doc holds only what
the code cannot say.

- `docs/README.md` says what each page holds and never holds. Read it
  before you write to a page.
- A doc holds guardrails, constraints, boundaries, sources of truth, and
  rules every screen or module obeys. "Every list filters by every facet
  of its items", not "the catalog filters by key".
- Fewer, more meaningful lines. A line states a principle to follow,
  never how the code works.
- A line stays only if it is one of these:
    - A rule, with all five true:
        1. It binds screens or modules not built yet. A decision for one
           feature or screen fails.
        2. It holds with no exception. A rule that needs one is worded
           wrong: reword it to the wider principle when that principle
           still tells a session what to do, or drop it.
        3. A future change can break it.
        4. No code, token, test, or lint enforces it, and reading the code
           does not show it.
        5. Breaking it is likely and costly.
    - A trap: a mistake that the code does not warn about, and that loses
      data, money, or privacy, or meets a framework limit. Framework
      limits go in a section of their own.
    - A procedure or a fact that a session gets wrong without the line,
      and that no recipe, config, or code shows.
- A decision made while building one feature never becomes a rule on its
  own. A new rule enters a doc only when the owner states it as a rule
  for all future work.
- A line that says what a shared component or helper does fails test 4:
  the component enforces it. Name a shared control only to say that a
  screen must use it.
- Never in a doc:
    - A log of decisions or changes, or what was tried. Why a line changed
      goes in the commit message.
    - What a screen or module does.
    - Anything about one release. That goes in the pull request.
    - A value: a size, a width, a duration.
    - How the platforms differ in behavior. The code holds that.
    - An edge case, or an exception to another rule.
    - A line that contradicts another page. A platform page adds to
      `docs/design.md`, never overrides it.
- What holds now, in the present tense.
- Written for agents: fragments, bullets, and tables in plain words. A
  reason only when it stops a future change from undoing the rule.
- A change that makes a line false fixes the line in the same change.

## Naming

- `violin`, never `fiddle`. Tune, never song. In the schema, the API, and
  every label. The reasons: the glossary in `docs/product.md`.
- Every name in code and docs is the standard term that a developer new
  to the project knows: a button is a button, a toolbar is a toolbar. No
  coined term. The glossary's terms are the only project vocabulary.
- Plain language everywhere: code, comments, docs, commit messages, and
  user-facing copy. The plainest word a non-native English speaker
  knows. No metaphor, colloquialism, idiom, slang, or trade
  jargon, unless the owner asks for it. "Is disabled", not "stands
  down". "Recording", not "take". "Toolbars and sidebars", not
  "chrome".

## Worktrees

- All work in a worktree, never in the main checkout.
- Create: `just worktree <branch>`. Never `git worktree add`.
- Remove: `just worktree-remove <branch>`. Never `git worktree remove`.
  It refuses a worktree with uncommitted changes. Never pass `--force` to
  git instead.
- Never `just dev-setup` in a worktree. It points the git hooks that every
  checkout shares at that worktree's venv, and removing the worktree
  breaks them.
- What the recipes do, and a worktree made another way:
  `docs/operations.md`, Worktrees.

## Task runner

[just](https://just.systems), a root justfile plus one module per folder.

- From the root: `just api::test`, `just web::lint`. Inside `api/`,
  `web/`, `site/`, or `apple/`: `just test` runs that module's recipe.
  `just --list` shows every recipe.
- No other task runner. No tool through `uvx`.
- Spell check: `just typos [paths]`.
- Lint and tests only through their recipes, never their tools directly.
  A recipe skips a gate that passed on the same files. A skipped gate
  passed: never run its tool another way to confirm it.
- Lint: always run the lint recipe, never skip it on your own judgment.
- Tests while you work, after each change and before each commit: only
  the tests for the code you changed, through the test recipe with
  arguments, such as `just api::test tests/test_jobs.py`,
  `just web::test src/features/tune`, or
  `just apple::test -only-testing:CrosstuneStoreTests`.
- Never run a full suite by hand: a test recipe with no arguments, or
  root `just test`. The pre-push hook runs every full suite the
  branch's changes reach. Exceptions: the owner asks, the
  combined-branch stage of a lane session, and the next bullet.
- A change that reaches a whole module's suite (a dependency, build or
  test config, shared fixture, migration, or API contract change): run
  that module's suite once, not root `just test`.
- A pre-push gate fails: rerun only the failing tests while you fix
  them, then push again.
- Before you add or change a gate: run `just gate --skill`, then read
  `docs/operations.md`, Gate cache.
- Web code, while you iterate: from `web/`, `pnpm exec eslint <files>`
  and `pnpm exec prettier --check <files>` on the changed files. Before a
  commit: `just web::lint` once.
- A new recipe, script, or developer tool: `docs/operations.md`, Recipes
  and tooling.

## Dev server and end-to-end tests

- `just dev` runs Postgres, migrations, the API, the web client, and the
  site. Each worktree has its own database and bucket.
- `just test` never runs Playwright. `just e2e` does. It spends the
  usage limits of the shared Clerk development instance: run it once,
  when a change to code its specs cover is finished, never while
  iterating. Setup: `docs/operations.md`, End-to-end suite.
- A renamed label, heading, or group name, or a redesigned screen: check
  `web/e2e/` and `web/scripts/gallery-shots.ts`. Those find elements by
  accessible name, and only `just e2e` and `just web::gallery-shots`
  catch a break.

## Apple app

- The `apple` module needs Xcode. Xcode 27 has no Simulator.app. Its
  simulators run in DeviceHub: `open -a DeviceHub`.
- Build only with the `apple` recipes. An `xcodebuild` that no recipe
  covers: `docs/operations.md`, Apple builds.
- Run the Mac app only with `just apple::run [app args]`, as a background
  command. Always end with `just apple::done`, also after a failed check.
  Never launch a build from DerivedData.
- Drive a running app with Peekaboo (Mac) or Maestro (iOS simulators).
  Commands: `docs/operations.md`, Drive a running app.
- The developer works on the same Mac:
    - Never bring the app forward.
    - Never send synthetic mouse or keyboard events.
    - Never pass `--foreground` to Peekaboo. Never use `peekaboo agent`.
- Maestro: always pass `--udid`. Several simulators run at once.

## Conventions

- Before adding, removing, or merging a color role, changing a color
  value, adding an allowlist entry to a color test, or lowering a
  contrast threshold: ask the owner.
- A ref that mirrors the latest render's value is `useLatest` from
  `web/src/ui/useLatest.ts`, named `<name>Ref`. Never a hand-written ref plus
  effect.
- A commit to internal tooling, such as the screenshot captures, the
  marketing shell, or a recipe, is `build`, never `feat`. The changelog
  lists only what users see.
