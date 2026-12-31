# Crosstune design rules

The rules that two or more platforms share, so the app behaves the same
for the people who use it. A platform page adds to this page and never
contradicts it:

- [Web](design-web.md)
- [Mac](design-macos.md)
- [iOS](design-ios.md): iPhone, compact iPad window
- [iPad](design-ipad.md): regular width, read after iOS

## Writing these pages

`CLAUDE.md`, Documentation, sets the gate. On top of it:

- A rule here binds two or more platforms. A platform page holds only
  what exists on that platform.
- A platform difference that is unintended is a bug: fix the code or
  track it as a bug, never document it as a platform rule.

## New experiences

A new experience is a screen, a flow, or a redesign.

1. Look for inspiration first: how the best-designed apps solve the same
   problem, from sources such as Mobbin and Apple's Human Interface
   Guidelines. Show the references in the design.
2. Design it as a Claude artifact.
3. Get the owner's review of the artifact before writing a spec or plan.

## Principles

Decide any case the rules below do not name.

- Match the best-designed apps on each platform: modern, polished
  interface, interaction, and motion that work the way people expect on
  that platform. Use the standard control or pattern for a job before
  inventing one.
- One design language, each platform's native form. Same tokens, rows,
  zones, and words everywhere.
- A tune, list, or recording opens as a page to read, not a form to fill
  in. Edit one field in place on the page. Edit several fields at once in
  a sheet.
- Layout follows the width of the column it sits in, never the device.

## Shared components

- Build every screen from the platform's shared components. A control,
  row, or layout that a second screen needs moves into the library first.
- One action reached from several places opens one component, over the
  current screen. Finishing returns the user where they were.

## Tokens

- Every color, text style, size, spacing, radius, shadow, and animation
  comes from the platform's tokens. A screen never types a value.
- Choose a color role by its job, as its token file states it, never by
  how it looks. Two fit: take the more specific one. Never add a role
  when one fits.

## Words

- A field, action, or thing has the same name on every screen and every
  platform.
- Control labels and screen titles use title case, in the style of
  Apple's style guide. Sentences and questions use sentence case.
- Button: bare imperative verb (Edit, Save, Delete). Object only when the
  target is ambiguous (Add Tune, Add to List).
- A button that changes several items at once carries the count (Archive
  3 Tunes).
- A name inside a question: straight double quotes,
  `Delete "Soldier's Joy"?`
- Help text: one or two sentences, with a period. Label: no period.
- Glyph-only control: named in words. Pointer platforms also show the name
  as a tooltip.
- Accessible name of a control acting on one item in a list or row:
  action plus the item's name, "Edit Soldier's Joy".
- Row title: the most specific name. Drop what the heading above already
  says.

## Color

- Text passes 4.5:1, glyphs 3:1, in both appearances and on every
  background a role sits on. A new role ships with a value in both
  appearances and a contrast test for every pair it carries.
- Never color alone: a state shown in color also shows in shape or
  words.

## Type

- Fixed-width digits (tabular numerals) wherever a number changes, such
  as a timer, or lines up in a column, so the digits never shift.

## Input

- Control and row size follow the input device, never the screen size:
  touch gets larger targets, a mouse or trackpad gets compact ones.
- Every action a gesture offers is also in a menu or on a visible
  control.
- A control revealed on hover keeps its place, its tab stop, and its
  accessible name, and keyboard focus reveals it too.

## Where controls go

| Zone                            | Holds                                                                       | Never holds            |
| ------------------------------- | --------------------------------------------------------------------------- | ---------------------- |
| Title                           | What the screen shows                                                       | Actions, filters       |
| Top bar of the screen or column | Main action first (Add), then one More menu                                 | Sort, view options     |
| Under the title                 | Action button row, property buttons, or filter row                          | Add, More menu         |
| List header                     | The count, then the control that arranges the view, directly above the rows | Add, filters           |
| App-wide                        | Controls that act across the whole app                                      | A screen's own actions |

- A section's button sits trailing on that section's heading.
- A control sits over the pane it acts on.
- The detail column shows a page or a map, never a list. With neither, it
  says what to choose and how.
- Resizing the window or rotating the device keeps the selection, the
  scroll position, the open page, and what is playing.
- A page never scrolls sideways, at any width or text size.

## Errors and states

- A failed action says on the screen what went wrong, and the message
  stays until the person acts.
- A field's error sits beside the field.
- Ask for a system permission the first time a feature needs it, never at
  launch. A note shown before the system prompt has one button, Continue,
  and no way to skip or close it: App Review rejects any other (5.1.1).
- A refused permission is said where its absence shows and on the
  feature's Settings page, with a control opening the system setting
  where the platform has one.
- A control that cannot act says why, on the screen.

## Lists

- Filters stay set until the person changes them, and the screen always
  shows that some are set.

## Selection

- A list whose items take bulk actions offers Select in its More menu and
  in every row's menu.
- Entering selection never moves a row up or down.
- An action that can be undone offers Undo in a short message, and
  through the platform's system undo where it has one.

## Forms

- An edit made in place saves when the editor closes. Only Escape
  discards it.
- Every form field has a visible label. A name only screen readers hear
  is not a label.
- A form accepts every value the API accepts. Suggestions help, and never
  force a choice from a list.
- Order fields by how often people use them. Rare ones go last.
- Which fields show is decided when the form opens. No field appears or
  disappears while the person edits.
- Typed work is never lost by accident: a sheet with unsaved changes
  never closes from a stray tap or swipe.
- A setting saves the moment it changes. A new setting goes on its
  category's page, never the top level of Settings.

## Overlays

- An action that deletes data asks first. The title asks the question and
  names what goes. The message says what happens, and when the data
  cannot come back.
- A toast (a short message that disappears on its own) never holds
  something the person must read or answer. One toast at a time.
- A tip explains only a gesture or behavior the screen cannot show on its
  own. It sits in the content beside what it explains, never over it.

## Pages

- An empty section shows only a way to add to it.

## Motion

- Use animation and motion wherever it makes the app clearer or more
  delightful, as the best-designed apps do: feedback on an action,
  transitions between screens and states, content arriving, a chart
  drawing in.
- Motion never gets in the way. Controls take input while anything
  animates, and no transition delays content the user asked for.
- Reduced motion: cross-fade or instant.
