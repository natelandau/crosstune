# Site

The marketing site at crosstune.app. These rules bind the site only; the app's
design rules in `docs/design*.md` do not apply here.

## Design

- Scrolling stays native. Never intercept it, snap it, pin a section, or tie a
  transform to the scroll position.
- Site copy uses the words players use: it can say song and fiddle, and says
  song list, never tune list. Code keeps the glossary's terms.

## Demos

- The demos in `src/demos/` do not follow the app: a change to an app screen
  never needs a demo change.

## Build

- After a change to `FONT_CHARS` or an update of a font package: run
  `just site::fonts`. No test fails when the committed fonts are out of date.
- New home page copy that states a product fact is an exported constant. Add it
  to `src/pages/llms.txt.ts` too: no test finds a missing one.
- A change to the hero needs `just site::og` to redraw the link preview.
