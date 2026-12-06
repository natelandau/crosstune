# Crosstune Mac design rules

Mac only. Read `design.md` first. This page wins on the Mac where they
differ. iPhone and iPad never take a rule from here.

- Follow Apple's Human Interface Guidelines: SF Symbols, system
  materials and fonts.
- A Mac branch in a shared view never changes iPhone or iPad drawing.
- Focus ring: only after keyboard focus, or on a text field being edited.
  A screen never draws a ring.

## Color

- `pressedOverlay`, Mac only: a press over a fill. Never a hover.

## Type and density

- Mac type and size tokens: `MacStyle`.
- Shared views take `Font.platform(_:mac:)`, which keeps the text style on
  iPhone and iPad.
- No Dynamic Type, so no text size setting.

## Glass

- `macGlass`, only on pane bar glyph controls. Never on a content button,
  the sidebar, or the dock.

## Buttons

- Natural width, never stretched across a sheet or column.
- Destructive filled only for the final confirm of an irreversible action.

## Where controls go

- Every column, detail included, puts its controls in its pane bar, never
  on its title's line or in the toolbar.
- A menu bar command, such as View > Sort By, shows the current
  screen's setting.

## Columns and selection

- Entering selection moves nothing on the screen.

## Pages

- System undo (Cmd-Z) plus a short banner with Undo replaces the toast.

## Sheets

- A sheet with a second step shows Back where Cancel sits, so Escape
  goes back one step.
- A sheet that switches its content in place takes one fixed height for
  all of it.

## Forms and fields

- A field that accepts any value shows the system's text suggestions
  under it.

## Settings

- A deeper screen in Settings opens as a sheet, never inside the tab,
  because its Back button would sit among the tabs.

## Motion

- A Mac sheet is its own window, so nothing zooms into it. The control
  that opens it answers with a symbol effect.

## Accessibility

- A custom control replacing a native one keeps its keyboard behavior
  under Full Keyboard Access.

## Framework limits

SwiftUI and AppKit behavior that a new screen runs into.

- Window or scene root carries `.tint(Palette.textPrimary)`. A view that
  needs the accent names `Palette.accent`, never `.tint`. AppKit-drawn
  pieces (list selection, focus rings, default buttons, alerts, menus,
  Settings tabs) ignore tint and take the `AccentColor` asset, whose
  universal entries carry the accent.
- `textSecondary` on an unemphasized selection (an inactive window, an
  unfocused list) fails contrast. The list does not report that state, so
  the row marks itself with `macRowSelected` and draws `textPrimary`.
- `FilterSearchField` is the one search field: pane bar, sheets, and
  editors. Never `.searchable`.
- A button style's body reads `isFocused` as false even while its button
  or menu holds focus. A Mac style reads `macButtonFocused`, set by
  `.macButtonFocus()` on the button or menu (`MacFocusEffectOff` and the
  menu helpers apply it).
- Unlike a column, a reading sheet puts its controls as icons on the
  title's line, never in a toolbar, where an overflow hides them.
- Form groups: `MacFormSection`, never a grouped `Form`, which draws a
  second label beside a row's own.
- Field: `.macField`. Never a right-aligned free-text field.
- A hidden hover-revealed control fades almost to clear, never fully,
  because SwiftUI drops a fully transparent view from the Mac accessibility
  tree.
