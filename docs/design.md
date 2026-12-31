# Crosstune design rules

The rules every screen follows, on every platform, so the app behaves the
same everywhere for the people who use it. A platform page adds to this
page and wins where the two differ:

- [Web](design-web.md)
- [Mac](design-macos.md)
- [iOS](design-ios.md): iPhone, compact iPad window
- [iPad](design-ipad.md): regular width, read after iOS

## Writing these pages

`CLAUDE.md`, Documentation, sets the gate. On top of it:

- A rule here binds every screen on every platform. A platform page holds
  only what exists on that platform.
- Each rule is one plain sentence a new screen can follow without asking.
  A rule that needs an exception, or names one screen, does not belong.
- A platform difference that is unintended is a bug: fix the code or
  track it as a bug, never document it as a platform rule.
- Gotchas (a framework limit, a crash, a workaround) go on the platform
  page under Framework limits, with the reason.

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
- Each kind of control has one place, set by the table under Where
  controls go.
- A tune, list, or recording opens as a page to read, not a form to fill
  in. Edit one field in place on the page. Edit several fields at once in
  a sheet.
- Layout follows the width of the column it sits in, never the device.

## Shared components

- Build every screen from the platform's shared components, in every
  place one fits. A screen never builds or restyles its own version of a
  control the library has.
- About to build a second copy of a control, row, or layout that another
  screen already has: move it into the library first, then use it from
  both screens.
- One action reached from several places opens one component, over the
  current screen. Finishing returns the user where they were.
- Every waveform and play control comes from the shared player
  components.

## Tokens

- Every color, text style, size, spacing, radius, shadow, and animation
  comes from the platform's tokens. A screen never types a value.
- Changing a token's value in its token file changes it everywhere. A
  restyle or a new theme is an edit to the token files only.
- Never add a color when an existing role does the job. No role fits:
  ask the owner.

## Words

- Every word in the interface is the same on every platform, unless a
  platform's own convention requires a different one.
- Control labels and titles use title case, in the style of Apple's
  style guide (Add to List, Play List from Tune). Break from it when
  title case would be wrong, such as a full sentence or question
  (Delete your account?) or words another company owns (Sign up with
  Apple).
- Button: bare imperative verb (Edit, Save, Delete). Object only when the
  target is ambiguous (Add Tune, Add to List).
- Acts on several items: carry the count ("Archive 3 Tunes").
- Title inside a message: straight double quotes, `Delete "Soldier's Joy"?`
- Help text: one or two sentences, with a period. Label: no period.
- Example placeholder: lowercase, ends in an ellipsis character
  (`U+2026`), never three periods.
- Opens more interface: the label ends in an ellipsis character
  (`U+2026`).
- Glyph-only control: named in words. Pointer platforms also show the name
  as a tooltip.
- Accessible name of a control acting on one item in a list or row:
  action plus the item's name, "Edit Soldier's Joy".
- Same field, same label on every screen and platform.
- Row title: the most specific name. Drop what the heading above already
  says.

## Color

| Tier       | Holds                                                          | Named by                                           |
| ---------- | -------------------------------------------------------------- | -------------------------------------------------- |
| Primitive  | Raw values                                                     | Hue and step: `blue-700`, `warm-gray-50`           |
| Role       | What a component paints with                                   | Job: `page-background`, `text-secondary`, `accent` |
| Data color | Keys, loops, the heatmap, stats measures, the tuner, waveforms | What it draws, defined from a role or primitive    |

- A screen names a role or a data color, never a primitive or a raw
  value.
- Choose the role whose job, as its token file states it, matches what
  the color does. Two fit: take the more specific one.
- No hue in a role name, so a role can point at any hue without a
  rename. A new palette changes primitives, never role names.
- Text passes 4.5:1, glyphs 3:1, in both appearances and on every
  background a role sits on. A new role ships with a value in both
  appearances and a contrast test for every pair it carries.
- Never color alone: a state shown in color also shows in shape or
  words.
- A failing color test means the change is wrong, never the test.
- A gray fill marks only a place to type.
- The leftmost column sits on `surface`: the sidebar where one shows,
  otherwise the list. Every other column sits on `page-background`.

## Type

- Fixed-width digits (tabular numerals) wherever a number changes, such
  as a timer, or lines up in a column, so the digits never shift.

## Input

- Control and row size follow the input device, never the screen size:
  touch gets larger targets, a mouse or trackpad gets compact ones.
- Touch: swipe actions, no hover reveals.
- Pointer: hover reveals, keyboard shortcuts.
- Hover-revealed control: hidden by opacity, keeps its place, tab stop,
  and accessible name. Keyboard focus reveals it too.
- Every gesture has a visible equivalent. Swipe actions are also menu
  items. A drag has Move.
- Long press or right-click on a row opens its menu.
- Playback shortcuts work wherever playback controls show. Other
  shortcuts are disabled while a text field or overlay holds the
  keyboard.
- Arrow keys move between rows, Enter opens, Escape closes the top
  overlay and then ends selection, Cmd-A or Ctrl-A selects all.

## Where controls go

| Zone            | Holds                                                                | Never holds            |
| --------------- | -------------------------------------------------------------------- | ---------------------- |
| Title           | What the screen shows                                                | Actions, filters       |
| Toolbar         | Main action first (Add), then one More menu                          | Sort, view options     |
| Under the title | Action button row, property buttons, or search field then filter row | Add, More menu         |
| List header     | Count leading, sort trailing, directly above the rows                | Anything else          |
| App-wide        | Controls that act across the whole app                               | A screen's own actions |

- A section's button sits trailing on that section's heading.
- A control sits over the pane it acts on.
- The detail column shows a page or a map, never a list. With neither, it
  says what to choose and how.
- Resizing the window or rotating the device keeps the selection, the
  scroll position, the open page, and what is playing.
- Nothing scrolls sideways where it can wrap or spread out instead.
- App-wide controls (Record, sheet-opening commands) are disabled behind
  every sheet, dialog, and file picker, and while a screen is selecting.

## Errors and states

- A failed action says on the screen what went wrong.
- Error placement: a field's error beside the field; a row action's
  error under its list; a screen action's error above the rows.
- A system permission is asked the first time a feature needs it. A
  control the person uses to turn on or start that feature opens the
  system prompt directly. Any other request comes after an inline note
  saying why, with one button, Continue, that leads to the system
  prompt. The note has no skip or close. Continue is the only way on
  (App Review 5.1.1).
- A refused permission is said where its absence shows and on the
  feature's Settings page, with a control opening the system setting
  where the platform has one.
- A control that cannot act says why, on the screen.

## Lists

- A search field's placeholder says what it searches, such as
  `Search Tunes`.
- Every list can be filtered by every property its items have. The
  filter sheet holds all of them. The filter row above the list offers
  shortcuts to the same filters.
- Filters stay set until the person changes them. The Filters control
  shows how many are set, and while any is set the list header shows the
  count as "11 of 84 tunes".
- A filter choice applies at once. Reset clears them all.
- Sort shows its choice and direction. Choosing the current choice again
  reverses it. Dates start newest first, names at A.

## Selection

- On a list, Select is in the More menu and in every row's menu. Escape,
  leaving the screen, or finishing an action ends selection.
- Selection holds only what the person can see. A row hidden by search
  or a filter leaves the selection, so a bulk action never touches rows
  out of view.
- A click or tap anywhere on a row selects or deselects it.
  Shift-click selects every row from the last one clicked, and a second
  Shift-click replaces that range.
- A bulk action ends selection when it finishes. An action that can be
  undone offers Undo.
- Editing several items at once shows each field's shared value, or
  `Mixed` where they differ, and saves only the fields the person
  changed.

## Forms

- An edit made in place saves when the editor closes. Only Escape
  discards it.
- Every form field has a visible label. A name only screen readers hear
  is not a label.
- Where the API accepts any value, the person can type their own.
  Suggestions help, but never force a choice from a list.
- Order fields by how often people use them. Rare ones go last.
- Accept as much input as possible. Reject a value only when the API
  would.
- Which fields show is decided when the form opens. No field appears or
  disappears while the person edits.
- Typed work is never lost by accident: a sheet with unsaved changes
  never closes from a stray tap or swipe.
- A setting saves the moment it changes. A new setting goes on its
  category's page, never the top level of Settings.

## Overlays

- In a menu, destructive items sit in their own group.
- An action that deletes data asks for confirmation first, in the app's
  own dialog. The title asks the question and names what goes. The
  message lists only what happens, and says when the data cannot come
  back.
- A toast (a short message that disappears on its own) never holds
  something the person must read or answer. Errors and questions stay on
  the screen until the person acts. One toast at a time.
- A one-time tip explains a gesture or behavior the screen cannot show
  on its own, the first time the person can use it. It sits in the
  content, next to what it explains, never over it. It shows once, and
  never two at a time.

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
