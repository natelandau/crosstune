# Crosstune web design rules

Web only. Read `design.md` first.

## Shared components

- A button hands its work back through `onPress`. Never start work and
  forget it.
- Never a second icon set beside `lucide-react`, and never a text
  character as an icon.

## Principles

- Never Apple's materials, such as blur or vibrancy.

## Navigation and layout

- Every page has a URL. A refresh or a shared link opens the same page at
  every window size.
- Opening a sheet or dialog never changes the URL.
- A scroll container under a pinned or floating bar is a `PaneScroller`,
  so a focused control is never hidden under the bar.

## Overlays

- A sheet, popover, or editor stays mounted and closes through `isOpen`,
  never `{open && <Sheet />}`: unmounting skips its exit. State that must
  start fresh each open remounts by key as it opens, or unmounts on
  `onClosed`.
- A sheet with a second step replaces its own content and shows Back. The
  step is never a second sheet.

## Forms

- An action in a group is a button in a row that names what it acts on,
  never a row of action-colored text.

## Keyboard

- A shortcut never takes a key that the focused control uses, or a
  combination the browser reserves, such as Cmd-N or Cmd-R.

## Accessibility

- A screen never draws its own focus ring.
- Headings never skip a level. A heading under a page's or sheet's title
  takes its level from `useSubheadingLevel`.
- In `forced-colors` mode, a glyph that shows meaning only by its fill
  paints in CSS system colors, such as `CanvasText`.

## Framework limits

- A role that mixes another (a tint, a hover) is computed where it is
  declared. A scope that redeclares the base redeclares the mix too, or
  the mix keeps the root's value.
- A number that changes keeps one font weight: the width of Geist's
  fixed-width digits changes with the weight.
- A fixed box for a number is sized in em. Never `ch` or figure spaces,
  which measure Geist's proportional zero.
- A mouse or touch drag of something on the page runs on pointer events,
  never the browser's drag and drop, which cannot slide the other rows
  aside.
- The playback engine's state changes at every tick. A view reads single
  fields with `useEngineState` and draws position from a `PlayheadClock`,
  never from the whole state.
- Moving an iframe to another parent reloads it, which restarts what
  plays. Every embed renders through `EmbedBox`.
- Opening a sheet takes longer the more the page under it holds. A long
  list that has no reorder uses `RowList` with `virtualized`.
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
  `viewTransition` prop, which ignores React's transition names. Each
  transition name is on the page only once.
- Neither React nor the browser turns motion off for reduced motion.
  Motion that uses neither the Motion library nor the duration tokens in
  `shape.css`, such as `element.animate`, checks the setting itself.
