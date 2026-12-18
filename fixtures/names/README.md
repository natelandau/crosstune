# Name fixtures

These cases pin the rule for lists of names: the recording Players, the tune Composer, and
Learned From. The API, the web client, and the Apple app each implement it. The API code is
`api/src/crosstune/names.py`.

Each case has an `input` with an `op`, a `value`, and for `text` a `limit`. `expected` holds
`names` for `tidy` and `split`, and `text` for the `text` op.

## Operations

- `tidy`: `value` is a list of entries. The result is a list of names.
- `split`: `value` is one piece of text. The result is a list of names.
- `text`: `value` is a list of names and `limit` is the column size. The result is the names
  joined as text, or `null`.

## The rule

- Tidy: break every entry at a comma, semicolon, or line break. Trim each piece and
  replace each run of whitespace with one space. Drop blank pieces and pieces that fold to
  nothing, such as a lone accent. When two names fold the same
  (see `fixtures/text/README.md`), keep the first. Keep the order. A stored name never holds a
  comma, a semicolon, or a line break.
- Split: break the text at a comma, semicolon, or line break. Break each piece again at `and`,
  `&`, `+`, or `/` that has whitespace on both sides, in any case. Then tidy. Use it for older
  text, such as data from before the lists. A name typed in an editor is tidied only, so
  "Simon and Garfunkel" stays one name.
- Text: join the names with a comma and a space. Stop before the first name that would make the
  text longer than `limit`, so a name is never cut. No names gives `null`. The limit counts
  Unicode code points, as Postgres does. It does not count UTF-16 units, bytes, or grapheme
  clusters.
- Same name: two names are the same when their folds are equal.
