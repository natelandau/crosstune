# Crosstune iOS design rules

iPhone and compact iPad windows. Read `design.md` first. Regular-width
iPad: this page, then `design-ipad.md`. Mac: never this page.

## Shared components

- The library is `CrosstuneDesign`. Its gallery opens with
  `-SampleShell -SampleScreen controls`.

## Tokens

- Before an `#if os` branch for a size or a text style, look in
  `PageStyle`, which holds one value per platform.
- A list in a column draws `columnListBackground()`, and a scrolling page
  draws `pageBackground()`. Never the system's white or black.
- Glass only on controls and on what floats over the page. Never behind
  page content or a text field.

## Keyboard

- No screen adds a gesture that closes the keyboard. The window has one,
  and a second conflicts with it.
- A view outside a field that focuses the field on a tap carries
  `keyboardFieldArea()`, or a tap there closes the keyboard.
- A screen or sheet whose only job is typing opens with the keyboard up. A
  search over a list opens with it down, so the list stays in view.
- A form of several text fields: Return moves to the next field. The last field's Return saves or ends the edit.

## Motion

- A presentation opened from a visible item zooms out of it and back.
- SwiftUI animations and transitions ignore Reduce Motion, and so does a
  plain `Motion` value. Use `phoneAnimation`, `phoneTransition`, or
  `Motion.stateChange`, or check Reduce Motion in the view.

## Accessibility

- Text that runs out of room wraps wherever it can, at every text size.

## Framework limits

SwiftUI and UIKit behavior that a new screen runs into.

- A `List` paints its own row background over the page. A row on the page
  background carries `unselectedRowBackground`.
- The window's tint is primary text, so `.tint` is never the accent. A
  view that needs the accent names `Palette.accent`.
- The system fills a confirm toolbar button and a focused list selection
  with the tint behind white, which primary text makes unreadable in dark
  mode. So a confirm item is a `ConfirmToolbarItem`, and a list that
  takes a selection carries `.accentSelectionTint()`.
- More is an explicit `Menu`. Loose overflow items lose a destructive
  item's separator and red role.
- A confirmation dialog's popover points at the view that carries it. Put
  it on the button, menu, or list row that asked. A row among many
  presents its own through `matching(_:)`.
- A system segment shows an image or a word, never both.
- A tab item cannot be a zoom source, so a sheet opened from the tab bar
  is a standard sheet.
- A widget whose background is a palette color carries
  `.containerBackgroundRemovable(false)`. On a dark home screen, iOS
  swaps a removable background for its own gray, and fills drawn on it
  lose contrast.
