# Crosstune Mac design rules

Mac only. Read `design.md` first. iPhone and iPad never take a rule from
here.

## Type and density

- Mac type and size tokens: `MacStyle`.

## Glass

- Glass is for glyph controls in the pane bar. A button with words takes
  a solid style, also over a map.

## Where controls go

- A column's toolbar is its pane bar. A column's or sheet's own controls
  never go in the window's toolbar, where an overflow hides them.

## Sheets

- A sheet with several steps keeps one height across them and shows Back
  where Cancel sits.

## Settings

- A deeper screen in Settings opens as a sheet, never inside the tab,
  because its Back button would sit among the tabs.

## Accessibility

- A custom control replacing a native one keeps its keyboard behavior
  under Full Keyboard Access.

## Framework limits

SwiftUI and AppKit behavior that a new screen runs into.

- The tint of every window and scene root is primary text. A view that
  needs the accent names `Palette.accent` itself. AppKit-drawn pieces
  (list selection, focus rings, default buttons, alerts, menus, Settings
  tabs) ignore the tint and take the `AccentColor` asset.
- A selectable list row marks itself with `macRowSelected`. The list does
  not report a gray selection (an inactive window, an unfocused list),
  where secondary text fails contrast.
- A button style's body reads `isFocused` as false even while its button
  holds focus. A Mac style reads `macButtonFocused`, set by
  `.macButtonFocus()`.
- Form groups: `MacFormSection`, never a grouped `Form`, which draws a
  second label beside a row's own.
- A text field in a form row takes `.macField`, with its text leading.
