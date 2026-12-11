# Play history cases

Each case describes one play that ends and checks whether a play event is written and with which fields.

- `input.play.kind` is `recording` or `link`.
- `input.play.timed` is `false` for a link the app cannot time: an embed, or a link opened in its own app or site. A link the app can time, such as an Apple Music song played through MusicKit, is `true`.
- `input.play.listenedMs` is how long the item played. `lengthMs` is its length, or `null` when unknown.
- `input.play.end` is how the play ended: `ended` (reached its end), `stop` (stopped or replaced by a new play that is not a skip), `skip` (next, previous, or jump), or `start` (a link that has just started or opened, with nothing to measure).
- `input.play.restartsPrevious` is `true` when the play restarts the item that played just before it.
- `input.play.openedExternally` is `true` when a link opened in its own app or site. `service` is the link's service, and `null` for a recording.
- `expected.written` is whether a play event is written. When it is `true`, `expected` also holds the row fields `listenedMs`, `timed`, `skipped`, `repeated`, `openedExternally`, and `service`.

The cases pin these rules:

- A timed play that is skipped is always written, at any length, with `skipped` true.
- Any other timed play is written at 10 000 ms, or at the item's full length when that is shorter.
- A link the app can time follows the timed rules, with `timed` true, its `service`, and `openedExternally` false.
- A link the app cannot time is decided once, at its start in the player or when it opens in its own app or site. It is written then with `listenedMs` 0, `timed` false, and `skipped` false. Any later end of it (skip, stop, or ended) writes nothing, because its row exists. `openedExternally` is true only when it opened in its own app or site.
- `repeated` is true when `restartsPrevious` is true: a repeat-one replay, or a previous that restarts the item (this includes previous at the first item).
- A recording has `service` null, `openedExternally` false, and `timed` true.
