# Crosstune

Rules for every session in this repository. Procedures for one kind of
task live in the pages under "Read by task".

## Read by task

| Task                                                                                               | Read                                                           |
| -------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| Any design or implementation work                                                                  | `docs/product.md`                                              |
| The stack, the API, the client's data layers, sign-in, links, or recordings                        | `docs/architecture.md`                                         |
| Sync, the local database, or a change to a synced row's shape                                      | `docs/architecture.md`, then `docs/sync.md`                    |
| A screen, row, form, gesture, or label, on any platform                                            | `docs/design.md`                                               |
| A Mac screen, row, control, or window                                                              | `docs/design.md`, then `docs/design-macos.md`                  |
| An iPhone screen, or an iPad screen in a compact window                                            | `docs/design.md`, then `docs/design-ios.md`                    |
| An iPad screen at regular width                                                                    | `docs/design.md`, `docs/design-ios.md`, `docs/design-ipad.md`  |
| A web screen, row, control, or sheet                                                               | `docs/design.md`, then `docs/design-web.md`                    |
| A new or changed design rule                                                                       | `docs/design.md`, "Writing these pages": which page it goes in |
| Setup, worktrees, recipes, gates, scripts, developer tools, Apple builds, a running app, tests, CI | `docs/operations.md`                                           |
| Writing or changing any test                                                                       | `docs/operations.md`, What a test checks                       |
| Writing or fixing a web test                                                                       | `docs/operations.md`, Web tests                                |
| Releases, deploys, rollback                                                                        | `docs/releases.md`                                             |
| Analytics events                                                                                   | `docs/analytics.md`                                            |
| The site, `site/`                                                                                  | `site/CLAUDE.md`                                               |

## Public repository

Everything committed is public: code, docs, comments, commit messages,
and pull requests. Never commit:

- Feature specs, plans, or design records.
- Host settings, credentials, or account details.
- Instructions for changing production accounts or data, such as granting a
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
  rules every screen or module obeys. "Filters stay set until the person
  changes them", not "the catalog remembers its key filter".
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

- A piece of music is a tune, never a song, and the instrument is a violin,
  never a fiddle, in the schema, the API, and every app label. The reasons:
  the glossary in `docs/product.md`.
- Every name in code and docs is the standard term that a developer new
  to the project knows: a button is a button, a toolbar is a toolbar. No
  coined term. The glossary's terms are the only project vocabulary.
- Plain language everywhere: code, comments, docs, commit messages, and
  user-facing copy. The plainest word a non-native English speaker knows. No
  metaphor, colloquialism, idiom, slang, or trade jargon. "Is disabled", not
  "stands down". "Recording", not "take". "Toolbars and sidebars", not
  "chrome".

## Worktrees

- Develop only in a worktree, never in the main checkout.
- Create: `just worktree <branch>`. Never `git worktree add`.
- Remove: `just worktree-remove <branch>`. Never `git worktree remove`.
  It refuses a worktree with uncommitted changes. Never pass `--force` to
  git instead.

## Task runner

[just](https://just.systems) is the only task runner. `just --list` shows
every recipe. From the root: `just api::test`. Inside a module's folder:
`just test`. No tool through `uvx`.

- Before each commit, run the lint recipe of every module you changed. Only
  a recipe's result counts as a pass. A skipped gate passed on the same
  files: never run its tool to confirm it.
- While you iterate on web code, check only the changed files, from `web/`:
  `pnpm exec eslint <files>` and `pnpm exec prettier --check <files>`.
- Run only the tests your change can break, through the test recipe: named
  tests, such as `just api::test tests/test_jobs.py`, or one module's suite
  once after a change to a dependency, build or test config, shared fixture,
  migration, or API contract. The pre-push hook runs every other suite the
  branch reaches. After a failure, rerun only the failing tests, then push
  again.

## Dev server and end-to-end tests

- `just e2e` spends the usage limits of the shared Clerk development
  instance. Run it once, when a change to code its specs cover is finished,
  never while iterating. Setup: the end-to-end names in `web/.env.example`.
- After you rename a web control or redesign a web screen, update `web/e2e/`
  and `web/scripts/gallery-shots.ts`. They find elements by accessible name,
  and `just web::test` does not run them.

## Apple app

- Xcode 27 has no Simulator.app. Its simulators run in DeviceHub:
  `open -a DeviceHub`.
- Build only with the `apple` recipes. An `xcodebuild` that no recipe
  covers: `docs/operations.md`, Apple builds.
- Run the Mac app only with `just apple::run [app args]`, as a background
  command. Always end with `just apple::done`, also after a failed check.
  Never launch a build from DerivedData.
- Drive a running app with Peekaboo (Mac) or Maestro (iOS simulators).
  Commands: `docs/operations.md`, Drive a running app.
- The developer works on the same Mac. Never take focus or send synthetic
  mouse or keyboard events, so never `peekaboo agent` or Peekaboo's
  `--foreground`.
- Maestro: always pass `--udid`. Several simulators run at once.

## Conventions

- Before adding, removing, or merging a color role, changing a color
  value, adding an allowlist entry to a color test, or lowering a
  contrast threshold: ask the owner.
- A commit to internal tooling, such as the screenshot captures, the
  marketing shell, or a recipe, is `build`, never `feat`. The changelog
  lists only what users see.
