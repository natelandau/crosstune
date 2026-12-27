# Import fixtures

`plain-list.json` pins how a pasted or opened plain-text tune list becomes
candidate titles: `readPlainList` in
`web/src/features/import/plainList.ts` and the reader in
`apple/CrosstuneKit/Sources/CrosstuneCommands/Import/PlainListReader.swift`.
Each case is an `input`, the `titles` it yields in order, and the
`lineCount` of non-blank lines, headings included. Both clients must
produce the same values.

The rules, in order:

1. Split the text on `\r\n`, `\r`, and `\n`.
2. Trim each line with the whitespace JavaScript's `trim()` removes. That
   set, here called whitespace, is exactly U+0009 to U+000D, U+0020,
   U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F,
   U+3000, and U+FEFF. U+0085 is not in it and stays.
3. Skip a blank line. It is not counted.
4. Count every other line in `lineCount`.
5. A line that ends with `:` is a heading. Skip it. A heading is found
   before any marker is stripped.
6. Strip leading markers repeatedly until none match. A marker is a
   bullet (`-`, `*`, `•`, `◦`, `▪`), a number followed by `.` or
   `)`, `#` and a number, or a checkbox (`[ ]`, `[x]`, `[X]`, `☐`,
   `☑`, `✓`, `✔`). A marker counts only when whitespace or the end of
   the line follows it, and the whitespace that follows is stripped with
   it. The whitespace is the set from rule 2, so a non-breaking space, a
   tab, and U+3000 count. Trim the result. A number is ASCII digits `0`
   to `9` only; an Arabic-Indic digit is not a number and stays in the
   title.
7. Split the line on the three-character string space, slash, space
   (`" / "`), scanning left to right without overlap, so each separator
   uses its own characters: `A / / B` is `A` and `/ B`. Trim each part
   and drop the empty ones. Every part carries the trimmed original line
   as its source.

A line whose title is empty after these steps, such as `-` or `1.`,
yields no candidate. A slash without spaces, a dash inside a title,
`---`, a number that starts a title without `.` or `)`, and a
parenthetical all stay in the title.

## review.json

`review.json` pins how candidate titles become review rows: `buildReview`
in `web/src/features/import/review.ts` and the builder in
`apple/CrosstuneKit/Sources/CrosstuneCommands/Import/ImportReview.swift`.
Each case holds a `catalog` of existing tunes (`title`, `alternate_titles`,
`archived`), the `titles` read from a list, and the `expected` rows in
order. Both clients must produce the same rows.

The rules, in order:

1. Cut a title longer than 200 code points to its first 200 code points
   and give the row the warning `shortened`. Count code points, not UTF-16
   units or grapheme clusters. The cut title is not trimmed again, so a
   space at the cut stays. A title of exactly 200 code points is kept
   whole, with no warning.
2. Fold each cut title with the shared fold (`fixtures/text/fold.json`).
   Two candidates whose folded titles are equal become one row, the
   first. Shortening comes first, so two titles that differ only past
   the cut merge. A title that folds to nothing is never merged.
3. A row is a duplicate when its title matches the title or an alternate
   title of any catalog tune under the same fold. Archived tunes count.
   A title that folds to nothing is never a duplicate, and a catalog
   title that folds to nothing matches nothing.
4. A duplicate starts unchecked; every other row starts checked.
5. Keep the first 500 rows after merging. Count the rest in `dropped`.
   A row dropped past the limit still holds its folded title, so a later
   candidate that folds the same merges into it and is not counted
   again.
6. Offer help when any row has a warning, when `dropped` is above zero,
   or when exactly one row came from a list of more than 20 lines.

The cases here hold fewer than 500 titles, so they never reach the
limit. The limit, merging before the limit is counted, and the help rule
are pinned by each client's unit tests instead.

## list.json

`list.json` pins how a pasted or opened list becomes tunes. Each case is
an `input` and the `expected` result: the `tunes` in order, and the
`lineCount` of non-blank lines, headings included. Both clients must
produce the same values.

A tune has a `title`, a `key`, its `modes`, a `tuning`, a `status`, and
its `links`. A value that the list does not give is `null`, or `[]` for
`modes` and `links`. A tune with a link and no title has the title `""`,
and the person must add one. A title is never corrected. Its capitals,
spelling, and punctuation stay.

### Words used in the rules

- **Character**: one Unicode code point.
- **Whitespace**: the set in rule 2 of `plain-list.json`. To trim is to
  remove whitespace from both ends.
- **Letter or number**: a character of any script whose Unicode
  General_Category is any kind of letter (starts with L) or any kind of
  number (starts with N). A regular expression writes this as `\p{L}` and
  `\p{N}`. Test each code point alone.
- **Word character**: a letter or number, or a character whose
  General_Category starts with M (a combining mark).
- **Separator**: one of `|` `,` `;` `:` `/` `-` `–` `—` `·` `•` `&` `+`.
- Where a rule says that **case does not matter**, it means the letters
  `a` to `z` and `A` to `Z` only. Everywhere else, case matters.
- Where a phrase in a rule has a space, such as `Key of`, the text can
  have any run of whitespace there.

### Read the lines

1. Split the text on `\r\n`, `\r`, and `\n`. Trim each line and skip a
   blank one. Count every other line in `lineCount`.
2. Set the addresses aside, as "Links and addresses" says. After this
   step, a line is a row of characters and bare addresses. In rules 3 to
   5, a bare address counts as one character that is not whitespace, a
   word character, a separator, or a mark.
3. Remove the Markdown marks, as "Marks" says. Trim the line.
4. Strip leading markers with rule 6 of `plain-list.json`, repeatedly,
   until none match. If this removes every character of a Markdown link's
   text, as in `[1](...). Lost Girl`, put a bare address for that link at
   the start of the line after all markers are gone. A line with nothing
   left gives no tune.
5. Make the line's text: a copy of the line with its bare addresses taken
   out, as "Take an address out" says. If the text is a heading, as
   "Headings" says, the line gives no tune, and its addresses are not
   used.
6. Read any other line for tunes, as "Tunes on a line" says.
7. Give each tune of the line the values of the headings above it. The
   heading's status always applies. The heading's key and modes apply
   together, and only to a tune that has no key of its own. A tune with
   its own key and no mode keeps no mode.

Every line that is not blank counts in `lineCount`, also when it gives no
tune: a heading, a marker with nothing after it, or a divider such as
`---`.

### Links and addresses

A bare address starts with `http://` or `https://`. Case does not matter.
It starts the line, follows a character that is not a word character, or
comes directly after a Markdown link.

- It runs to the next whitespace, `<`, `>`, `"`, or `|`, to the start of a
  Markdown link, or to the end of the line. An address inside the text of
  a Markdown link ends with that text at the latest.
- Then its last character is dropped, repeatedly, while that is one of
  `.` `,` `;` `:` `!` `?` `'` `*` `~` `` ` ``, or a `)` or `]` with no
  partner inside the address. The dropped characters stay in the line.
- It needs at least one character after `://`. Without one, it is
  ordinary text.

A closing bracket has a partner when, counted from left to right, an
earlier opening bracket of the same kind is still open.

A Markdown link is `[text](address)`. Find these before the bare
addresses, from left to right, at each `](`:

- The text starts after the `[` that is the partner of this `]`. Brackets
  in the links already found do not count. The text cannot hold another
  Markdown link.
- After `](` and optional whitespace, the address starts with `http://` or
  `https://`. Case does not matter. It ends before the first whitespace,
  or before the first `)` with no partner inside the address. It needs at
  least one character after `://`.
- After the address there can be whitespace and a link title. A link title
  is text in `"` or in `'`, and it ends at the next same quote. After
  optional whitespace, a `)` ends the link.
- Anything else, such as `[Lost Girl](notes.md)`, is not a link and stays
  as written.

Replace a Markdown link with its text. Each character of the text belongs
to the link. A `!` directly before the `[` is removed too.

Some links have a text that is not a title. Replace such a link, text and
all, with a bare address instead. This is a **label link**. From then on,
it is a bare address in every rule. To find these links, put a space in
place of each bare address in the text, and compare what is left:

- The text has no letter or number, such as `[▶](...)`.
- The text, after a trim, is only one marker, such as `1.`, `#3`, or `[x]`.
- The text is only labels. First remove every character that is not a
  letter or number from both ends. The rest must be one label, or several
  labels with whitespace between them, such as `YouTube video`. Case does
  not matter.

The labels are:

- `Apple Music`, `Bandcamp`, `Internet Archive`, `Slippery-Hill`,
  `Slippery Hill`, `SoundCloud`, `Spotify`, `TIDAL`, `YouTube`,
  `YouTube Music`
- `ABC`, `audio`, `here`, `link`, `links`, `listen`, `MP3`, `notation`,
  `PDF`, `recording`, `recordings`, `sheet music`, `source`, `tab`, `tabs`,
  `video`, `videos`

So `Lost Girl: [video](...), [tab](...)` is one tune with two links. A
label link beside a link with a title goes to the title before it on the
line, or to the first title when there is none before. Step 4 of "Tunes on
a line" has the full rule, medleys included.

An address is kept exactly as written.

### Take an address out

Do this for each bare address, from left to right:

1. Remove the address. On each side, set aside the run of whitespace and
   separators directly next to it.
2. If the next thing on the right is another bare address, remove that
   address too, forget the run on the right, and set aside the run after
   it. Repeat this step.
3. If the characters now on both sides are `(` and `)`, `[` and `]`, or
   `<` and `>`, remove both. Forget both runs, set aside the runs that are
   now on each side, and go back to step 2.
4. Put something back only when there is text on both sides. Put nothing
   when the left side ends with `(`, `[`, or `<`, or the right side starts
   with `.`, `!`, `?`, `)`, `]`, or `>`. Otherwise put back one run as it
   was written: the right one if it has a separator, or else the left one
   if it has a separator. If neither has one, put one space.

So `Lost Girl - https://example.com/1` becomes `Lost Girl`, and
`Lost Girl - https://example.com/1 - Bruce Molsky` becomes
`Lost Girl - Bruce Molsky`.

### Marks

The marks are `**`, `__`, `~~`, `*`, `_`, and `` ` ``. Take them in this
order. For each one:

1. Find the first opening mark, from the left, that has a closing mark.
   Use the nearest closing mark. Remove both marks. The text between them
   stays.
2. Repeat until there is no pair. Then take the next mark.

An opening mark has no word character directly before it, and no
whitespace directly after it. A closing mark has no whitespace directly
before it, and no word character directly after it. The two marks do not
overlap, and there is at least one word character or bare address between
them. A mark with no pair stays, so `a_b_c` and `***` keep their
characters. A backslash has no special meaning.

### Headings

First look at the line's text:

- A text that starts with `#` is a heading. Its level is the number of `#`
  at the start. Remove them and trim. If the rest ends with whitespace and
  a run of `#`, remove that run, and trim. A number such as `#3` is
  already gone, because it is a marker.
- Any other text that ends with `:` is a heading with no level.
- A text with neither is a heading with no level only when it is one of
  the forms below that need no `#` and no `:`.

Then remove one `:` from the end, if there is one, and trim. The whole
text that is left can name a status or a key. Case does not matter:

| Form                                                             | Sets                                |
| ---------------------------------------------------------------- | ----------------------------------- |
| A status form from the next table                                | The status                          |
| `Key of` and a key                                               | The key and its mode, if it has one |
| A key and `tunes`                                                | The key and its mode, if it has one |
| `Tunes in` and a key                                             | The key and its mode, if it has one |
| `Key` and a key                                                  | The key and its mode, if it has one |
| `Key`, `:`, and a key, with or without whitespace around the `:` | The key and its mode, if it has one |
| A key alone, only after `#` or before `:`                        | The key and its mode, if it has one |

| Status          | Forms                                                                                                                                                                | Only after `#` or before `:` |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------- |
| `known`         | `Known`, `Known tunes`, `Learned`, `Learned tunes`, `Tunes I know`, `Tunes I've learned`                                                                             | `Know`, `I know`             |
| `learning`      | `Learning`, `Currently learning`, `Working on`, `Currently working on`, `Tunes I'm learning`, `Tunes I am learning`, `Tunes I'm working on`, `Tunes I am working on` | `In progress`                |
| `want_to_learn` | `Unknown`, `Want to learn`, `want_to_learn`, `To learn`, `Tunes to learn`, `I want to learn`, `Tunes I want to learn`                                                |                              |

The apostrophe in a form can be `'` or `’`. `Unknown` is the app's label
for `want_to_learn`. A key alone with no `#` and no `:`, such as `G`, is a
title. There are no other forms.

Keep a list of the headings in force, in order. It starts empty.

- A heading with a level first removes every heading with no level, and
  every heading with the same level or a greater number. Then, if it names
  a status or a key, add it to the end. If it names neither, add nothing.
- A heading with no level that names a status or a key first finds the
  first heading in the list of the same kind, status or key. It removes
  that heading and every heading after it. Then add it to the end.
- A heading with no level that names neither, such as `Festival 2019:` or
  `Tunes in D and G:`, removes every heading in the list.

The status in force is the last status in the list. The key in force is
the last key, with its own mode.

So the kind that comes first is the outer one. In `Learning`, `D tunes`,
`G tunes`, `Known`, the key changes under Learning, and Known clears the
key. A `#` heading ends every heading with no level, and an unknown heading
with a `:` ends every heading. A missing key or status is easier to
correct than a wrong one.

### Tunes on a line

1. Cut the line into pieces, one before each Markdown link after the
   first. When a `(` or `[` is directly before that link, cut before the
   bracket. A line with one Markdown link, or none, is one piece. Then cut
   each piece again, as "Titles with their own addresses" says. Then clean
   both sides of every cut, as "Clean a cut" says.
2. Split each piece into parts on the three characters space, slash,
   space (`" / "`), from left to right without overlap. Trim each part and
   drop the empty ones. A part that is only endings is not a tune. It
   joins the part before it. Only when there is none before, it joins the
   part after it. Test a part with its bare addresses taken out, and put
   `" / "` between parts that join. Step 5 then reads the joined part as
   one title, and it reads endings only at the end. So `Lost Girl / A` is
   Lost Girl in A, and `A / Lost Girl` is a whole title with no key.
3. Take the bare addresses out of each part. A part that has a letter or
   number left gives one tune, and what is left is its title. A part with
   none gives no tune. If it had a bare address, it is an address with no
   title. So `---`, `***`, and `====` give nothing.
4. Give the links to the tunes of the piece:
   - A tune gets a Markdown link when its part holds a character of that
     link's text. So each tune of a linked medley gets the link.
   - If the piece holds only one address, it is a bare one, and there is
     no word character before it or none after it, every tune of the
     piece gets it.
   - Otherwise a tune gets the bare addresses in its own part. The
     addresses of a part with no title go to the nearest tune before it
     in the piece, or to the first tune after it if there is none before.
   - If the piece has no tune, each different address in it gives a tune
     with the title `""`.
5. Read the key and the tuning at the end of each title, as "Endings"
   says.
6. Join tunes from different pieces. Take the tunes from left to right. A
   tune with a title joins the first tune of an earlier piece that has
   exactly the same title and that agrees with it. The same title means
   the same code points, so a composed `é` and an `e` with a combining
   mark differ. Two tunes agree when their keys, their modes, and their
   tunings are each equal or missing on one of them. The joined tune keeps
   its place, fills its missing values from the other, and gets the
   other's links.

The links of a tune are in the order they are on the line. The same
address is listed once, at its first place. The place of a Markdown link
is its `[`, so it comes before an address in its own text.

### Titles with their own addresses

A piece can hold several titles, each with its own address:
`Lost Girl https://example.com/1, Lost John https://example.com/2`. Look at
what the piece holds, from left to right:

- A **link** is a bare address or the text of a Markdown link.
- A Markdown link and everything in its text, bare addresses included,
  count as one title and one link.
- A **title** is the text of a Markdown link, or the text before, between,
  or after links. Remove whitespace and separators from both ends of that
  text. It is not a title when it is only endings, when it is only joiners
  with whitespace or separators between them, or when "Links and
  addresses" says that a link with this text has no title: no letter or
  number, only a marker, or only labels. Skip text that is not a title.
- Text is also not a title when the piece's Markdown link is somewhere
  before it and the next link after it is a label link. In
  `[Lost Girl](...) - Bruce Molsky [video](...)`, the text is a note about
  Lost Girl. The line is one tune with the title `Lost Girl - Bruce Molsky`
  and both links.

If the first of these is a title, each link belongs to the title before
it. Cut after a link when a title is next, and that title is a Markdown
link or has a link somewhere after it. The cut is directly after the link,
and after any `)`, `]`, or `>` directly next to it. Endings that come next
stay with the title before them, so the cut is after them. They are the
longest text after the link that is only endings and that ends in one of
these ways:

- Its last ending is in brackets.
- A separator comes next, and after it comes whitespace or a link.

If the first of these is a bare address, each link belongs to the title
after it. Cut before a link when a title is directly before it in this
order, and the link is a Markdown link or has a title somewhere after it.
The cut is before any `(`, `[`, or `<` directly next to the link.

### Clean a cut

Text between two titles that only joins them belongs to neither. A
**joiner** is one of `and`, `or`, `into`, `then`, `&`, `+`, `>`, `->`, and
`→`. A word must be in small letters, so `And So On` is a title.

At every cut, do this until nothing changes:

- Remove whitespace, separators, and joiners from the end of the left
  piece.
- Remove whitespace, separators, joiners, `.`, `!`, and `?` from the start
  of the right piece.

A joiner counts only when each side of it is whitespace, a separator, a
link, or the end of the piece. A `>` does not count when it closes a `<`
directly before the address. Never remove an address or a character of a
Markdown link's text.

So `[Lost Girl](...) and [Lost John](...)` gives Lost Girl and Lost John.
In `[Lost Girl](...) live and [Lost John](...)`, the first title is
`Lost Girl live`.

### Endings

An ending is a key, a tuning, or both, at the end of a title. It has one
of these forms:

- **In brackets**: `(...)` or `[...]` that ends the title. The start is
  the partner of the last bracket. Inside, after a trim, there is only a
  key, only a tuning, or one of each in either order. Whitespace, `,`, `;`,
  or `/`, or a run of these, stands between the two.
- **Bare**: a key, or a tuning in letters, that ends the title and has
  whitespace before it.

A text is **only endings** when it is one or more keys, tunings in letters,
or endings in brackets, with whitespace or separators between them.
Whitespace and separators at its ends make no difference.

Take endings off the title like this:

1. If the title ends with an ending, take it off. Then remove whitespace
   and separators from the end of the title. Do not take an ending off
   when no letter or number would be left.
2. After a tuning in letters, bare or alone in brackets, also take off a
   name of that tuning that is in front of it. The name has whitespace
   before it, and case does not matter. `Calico`, `Dead Man`, `Sawmill`,
   and `Irish` stay, because they are also words in titles. Remove
   whitespace and separators from the end again.
3. Repeat from step 1 until there is nothing to take. Take at most one key
   and one tuning. An ending that has a kind already taken is not taken,
   and stops the repeat.
4. If what is left still ends with an ending, or is only a key or a tuning
   in letters, the line is not clear. The title stays whole, and the tune
   has no key and no tuning of its own.

A bare ending is part of the title, and is not an ending, when only
whitespace stands between it and one of these words. Case does not matter,
and the word is everything back to the whitespace before it:

- `a`, but only before a key, because `A AEAE` is a key and a tuning
- `an`, `the`, `my`, `i`
- `and`, `or`, `&`, `+`
- `as`, `at`, `en`, `for`, `from`, `in`, `of`, `to`, `with`
- `chord`, `class`, `exhibit`, `grade`, `key`, `letter`, `model`, `no`,
  `no.`, `number`, `part`, `plan`, `section`, `side`, `string`, `type`,
  `version`, `vitamin`
- `mr`, `mr.`, `mrs`, `mrs.`, `ms`, `ms.`
- `cross`, `double`, `drop`, `open`, `standard`

So `Waltz in A`, `Just As I Am`, and `Cluck Old Hen Cross A` stay whole.

### Keys

A key is a letter, then an optional sharp or flat, then an optional mode.

- The letter is `A` to `G`. In a title it must be a capital.
- The sharp or flat is `#`, `♯`, `b`, or `♭` directly after the letter, or
  the word `sharp` or `flat` after whitespace or one hyphen.
- The result must be one of these 17 keys, written this way in `key`: `A`,
  `A#`, `Ab`, `B`, `Bb`, `C`, `C#`, `D`, `D#`, `Db`, `E`, `Eb`, `F`, `F#`,
  `G`, `G#`, `Gb`.
- The mode is a word from the table, after whitespace or one hyphen. `m`,
  `min`, and `maj` can also be directly after the letter or the sign `#`,
  `♯`, `b`, or `♭`. The single letter `m` can be only there.

| Mode in `modes` | Written as                  |
| --------------- | --------------------------- |
| `major`         | `major`, `maj`              |
| `minor`         | `minor`, `min`, `m`         |
| `mixolydian`    | `mixolydian`, `mixo`, `mix` |
| `dorian`        | `dorian`, `dor`             |
| `modal`         | `modal`                     |

Case does not matter for `sharp`, `flat`, and a mode after whitespace or a
hyphen. In a title, `b` and a mode directly after the key must be small
letters, so `AM` is not A minor. In a heading, case does not matter for
any part. A key with no mode gives `[]`, not `major`.

### Tunings

These are the tunings that the app suggests. `tuning` holds the letters as
they are in this table.

| Letters   | Names               | Name alone in brackets |
| --------- | ------------------- | ---------------------- |
| `GDAE`    | `Standard`, `Irish` | No                     |
| `AEAE`    | `Cross A`           | Yes                    |
| `GDGD`    | `Cross G`           | Yes                    |
| `ADAE`    | `High Bass`         | Yes                    |
| `AEAC#`   | `Calico`            | Yes                    |
| `DDAD`    | `Dead Man`          | Yes                    |
| `gDGBD`   | `Open G`            | No                     |
| `gCGBD`   | `Standard C`        | Yes                    |
| `gCGCD`   | `Double C`          | Yes                    |
| `gDGCD`   | `Sawmill`           | Yes                    |
| `aDADE`   | `Double D`          | Yes                    |
| `CGDA`    | `Standard`          | No                     |
| `EADGBE`  | `Standard`          | No                     |
| `DADGAD`  |                     |                        |
| `DADGBE`  | `Drop D`            | Yes                    |
| `DADF#AD` | `Open D`            | Yes                    |
| `DGDGBD`  | `Open G`            | No                     |
| `GDAD`    |                     |                        |
| `ADAD`    |                     |                        |
| `DAd`     |                     |                        |
| `DAA`     |                     |                        |
| `DAG`     |                     |                        |
| `DAC`     |                     |                        |

- Case does not matter for a tuning of four or more strings. A tuning of
  three strings must be exactly as in the table, so `Dad` is a word. `♯` is
  the same as `#`.
- In brackets, a tuning is its letters, a name with Yes in the table, or
  any of its names and then its letters. The letters can have their own
  brackets: `Cross A (AEAE)`. Whitespace before those letters is optional
  only when they have brackets. Case does not matter for a name.
- A name with No belongs to more than one tuning, or can mean something
  else, so it needs the letters.
- A bare tuning is its letters only.

## needs-ai.json

`needs-ai.json` pins when a list goes to AI because these rules cannot
read it well. Each case is an `input` and `needsAI`. The rules of
`list.json` run first. `needsAI` is true when any of these is true:

1. More than one line in five is longer than 80 characters. Measure the
   line's text from rule 5 of `list.json`, with no marks, markers, or
   addresses.
2. More than one line in five has three or more titles between commas.
   Cut the line into pieces with step 1 of "Tunes on a line", and take the
   addresses out of each piece. The line counts when at least one piece
   does. Split the piece on `,` and trim. A title here has at least one
   letter (General_Category L). It is not a whole key or a whole tuning as
   a title's brackets can hold them, and it is not `the`, `a`, or `an`,
   where case does not matter.
3. The list has more than 20 lines and gave exactly one tune.

The lines are those that `lineCount` counts, headings included. More than
one in five means that five times the number of such lines is greater than
`lineCount`. The two kinds of line in 1 and 2 are counted apart.

## track-titles.json

`track-titles.json` pins the tune title that a track title from a music
service gives. Each case is an `input` and the `title`. Whitespace and
word character mean the same as for `list.json`.

Trim the title. Then remove a note from its end, trim, and repeat until
the title does not end with a note. A note is one of these:

- `(...)` or `[...]` that ends the title, when the text inside is a note
  text. The start is the partner of the last bracket.
- The text after the last hyphen, `–`, or `—` that has whitespace on both
  sides, when it is a note text. The dash goes too.

Never remove a note when no word character would be left. A note in the
middle of a title stays.

Trim the text and compare it. Case does not matter for `a` to `z`. A note
text is one of these:

- It holds the word `remaster` or `remastered`, with no word character
  directly before or after it.
- It is `live`.
- It starts with `live`, whitespace, and then `at`, `from`, `in`, `on`,
  `recording`, `session`, `version`, or four digits `0` to `9`. No word
  character comes directly after these.
- It starts with `feat`, `feat.`, `ft`, `ft.`, or `featuring`, then
  whitespace and at least one more character.

Everything else stays, such as `(Hop High Ladies)`.
