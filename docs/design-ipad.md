# Crosstune iPad design rules

iPad at regular width. Read `design.md`, then `design-ios.md`.

## Tokens

- A size only the iPad uses is a `PadStyle` token.

## Columns

- From the content column, a page the detail column can show opens there,
  in place of the page on show. It is never pushed over the content
  column.

## Rows and selection

- Row controls stay visible with a pointer, since a control waiting for
  hover is invisible without one.

## Framework limits

SwiftUI and iPadOS behavior that a new screen runs into.

- A column in the split carries the window's size class, regular however
  narrow the column. A view that must fit the column reads the column's
  width.
- A sheet's environment carries the presentation's size class, not the
  window's. The shell hands the window's width down as `windowIsRegular`.
