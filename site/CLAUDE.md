# Site

The marketing site at crosstune.app. These rules bind the site only; the app's
design rules in `docs/design*.md` do not apply here.

## Design

- Devices are drawn to scale. Each device is built at its native size and one
  scale applies to a whole composition (`src/demos/camera.ts`), so a phone and
  a browser beside it keep true text sizes. Crop a device at the panel edge
  rather than shrinking it.
- A device never paints through another: every device on a stage is its own
  layer.
- Scrolling stays native: no scroll-jacking, no snap, no pinned runways, no
  scroll-linked transforms. A demo plays only while it is in view.
- Coral is the brand color and can be used freely; the app's color rules do not
  bind the page.
- Site copy can say "song", and says "song list", never "tune list". This
  overrides "Tune, never song" in the root `CLAUDE.md`. Code keeps "tune".
- The app calls them scans, never notation.

## Demos

- The demos in `src/demos/` are HTML drawings of the app, not captures. They
  do not follow the app: a change to an app screen never needs a demo change.
- A demo's markup is a pure function rendered at build time, so the page and
  its first frames read without a script. Its script only animates.
- Each demo is one `role="img"` with an `aria-label` and `data-nosnippet`; the
  drawn screens inside are `aria-hidden`.
- Icons come from the `lucide` package's icon nodes, built into one sprite by
  `src/demos/sprite.ts`. The status bar's signal and battery are drawn device
  chrome, not icons, and live in `src/components/Icons.astro`.

## Build

- Fonts are subsets of the fontsource files, committed in `src/assets/fonts/`.
  A character outside `FONT_CHARS` (`src/styles/fontChars.ts`) fails a test:
  add it there and run `just site::fonts`.
- `/llms.txt` is built from the same copy constants as the page. Add new copy
  as a constant so both stay in step.
- A change to the hero needs `just site::og` to redraw the link preview.
