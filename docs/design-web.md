# Crosstune web design rules

Web only. Read `design.md` first.

## Shared components

- The library is `web/src/ui`, reviewed on `/gallery`. A new kind of
  control goes into both. A lint exception needs the owner's approval.
- A button's `onPress` returns its promise, or, for work that starts
  after a confirmation, passes it to the `track` argument it receives.
  Never fire work and forget it.
- Every icon is a `lucide-react` named import, sized with a `size-*`
  class, and `aria-hidden` inside a control that has an accessible name.
  No text character as an icon, no second icon set. A hand-drawn glyph
  only for the brand mark, or for a control's shape that animates between
  states, which a static icon cannot.

## Principles

- Apple's tokens, rows, zones, and words in the shape a browser gives them.
  Never Apple's materials (blur, vibrancy, translucent bars).

## Tokens

- Type and shape tokens: `web/src/theme/`. Motion tokens: `motion.ts`
  and `shape.css` there.
- Text quieter than secondary is `t-caption` in `text-secondary`, never
  `text-secondary` faded or `text-tertiary`, which fall under 4.5:1.
- Sizes in rem, so the text size setting scales every role. Page width
  caps in px, so the text size setting scales type, not the column.

## Frames

- `web/src/platform/` decides frame and density. No screen asks which
  device it is on.

## Navigation and layout

- Every tune, list, and recording has one URL. A refresh or a shared
  link opens the same place at every window size.
- Opening a sheet or dialog never changes the URL.
- A scroll container under a pinned or floating bar is a `PaneScroller`,
  so a focused control is never hidden under the bar.

## Overlays

- A sheet, popover, or editor stays mounted and closes through `isOpen`,
  never `{open && <Sheet />}`: unmounting skips its exit. State that must
  start fresh each open remounts by key as it opens, or unmounts on
  `onClosed`.
- A sheet with a second step replaces its own content and shows Back. It
  never opens a second sheet over itself.

## Selection

- With a pointer, a Cmd-click, Ctrl-click, or Shift-click also starts
  selection, in addition to Select in the menus.
- Input type decides the selection mark, never the frame: square for a
  pointer, round for touch.
- Entering selection never moves a row up or down.

## Forms

- An action in a group is a button in a row that names what it acts on,
  never a row of action-colored text.

## Keyboard

- Single-key shortcuts only on pointer frames. A shortcut never takes a
  key from the focused control or row: a focused button, field, or row
  keeps Space and Enter.
- Never take a combination the browser owns (Cmd-N, Cmd-R).
- Tab crosses panes in DOM order.

## Accessibility

- The focus ring comes from `web/src/ui/focus.css` only. A screen never
  draws its own.
- Headings never skip a level. A page's title is h1, a sheet's or section's
  h2. A heading under one takes `useSubheadingLevel` from
  `web/src/ui/headingLevel.ts`.
- In `forced-colors` mode, a glyph that shows meaning only by its fill (a
  status or key glyph) paints in CSS system colors such as `CanvasText`.
  This is the one place a system color is allowed.

## Framework limits

- A role that mixes another (a tint, a hover) is computed where it is
  declared. A scope that redeclares the base redeclares the mix too, or
  the mix keeps the root's value.
- Geist's tabular width changes with weight, so a counting figure keeps
  one weight. Numbers that change or line up take `t-num`.
- A fixed box for a number is sized in em. Never `ch` or figure spaces,
  which measure Geist's proportional zero.
- iOS Safari zooms into a text field under 16px, so touch fields never go
  below it.
- A drag runs on pointer events, never the browser's drag and drop, whose
  drag image and drop line cannot lift a row or slide the others.
- The playback engine reports its position at every tick. A view reads the
  engine's discrete facts with `useEngineState`, and draws position from a
  `PlayheadClock` (`features/player/playheadClock.ts`): DOM writes each
  frame, a render only when its text changes. Never subscribe to the whole
  engine state.
- Moving an iframe to another parent reloads it. Every embed renders
  through `EmbedBox` from `features/player/EmbedHost.tsx`, which keeps one
  iframe mounted and places it over the box a view reserves.
- Opening a sheet costs time in proportion to the page under it, so a list
  that can sit behind a sheet renders through the virtualized `RowList`.
- A virtualized `RowList` hands a row's element to another row as it
  scrolls. State inside a row's content sits under a `key` of the row's id,
  or it carries over to the next row.
- Open a third-party overlay inside the page (a store checkout, a file
  picker) only after the sheet that asked for it has closed, and show no
  toast over it. Otherwise the overlay sits under the sheet's inert page.
- Browsers block a tab opened after a network wait or after a menu
  dismisses. A page whose address needs a network answer opens a blank tab
  during the tap, then sends it on.
- Page motion is React's `<ViewTransition>`. Never React Router's
  `viewTransition` prop, which ignores React's transition names. Set a
  shared transition name only in the phone and split frames, where the
  list is hidden. Names must be unique on the page.
- Neither React nor the browser honors reduced motion, so motion goes
  through Motion (turned off by `AppMotion`) or `shape.css` (which turns
  off view transitions).
- MapKit JS answers a search through a callback, not the promise its
  online documentation shows. Check a MapKit call against the shipped
  version.
