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

First replace each U+0000, and each surrogate with no partner, with U+FFFD,
because the server cannot store them. This is so for every text, for every
CSV, TSV, and text file, and for the text of every workbook cell and tab
name, before any other rule.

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
   drop the empty ones. A `" / "` inside an ending in brackets, as
   "Endings" defines it, does not split, also when text follows the
   brackets. Test the brackets with their bare addresses taken out. A part
   that is only endings is not a tune. It joins the
   nearest part before it that is not an address with no title (step 3),
   or else the first such part after it. Test a part with its bare
   addresses taken out, and put `" / "` between parts that join. Step 5
   then reads the joined part as one title, and it reads endings only at
   the end. So `Lost Girl / A` is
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
   - If the piece has no tune, each different address in it, a Markdown
     link's too, gives a tune with the title `""`.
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
  count as one link, with at most one title.
- A **title** is the text of a Markdown link, or the text before, between,
  or after links. Remove whitespace and separators from both ends of that
  text. Neither kind is a title when it is only endings, when it is only
  joiners with whitespace or separators between them, or when "Links and
  addresses" says that a link with this text has no title: no letter or
  number, only a marker, or only labels. Skip text that is not a title. A
  Markdown link with such a text is still a link.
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

If the first of these is not a title, each link belongs to the title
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
   and `Irish` stay, because they are also words in titles. A name also
   stays when no letter or number would be left. Remove whitespace and
   separators from the end again.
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
  any of its names and then its letters. Whitespace, `,`, `;`, or `/`, or
  a run of these, stands between the name and the letters, as in
  `Cross A / AEAE`. The letters can have their own brackets, and then
  nothing is needed between: `Cross A (AEAE)`. Case does not matter for a
  name.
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
   where case does not matter. A key with a tuning, such as `G AEAE`, is a
   title here.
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

## columns.json

`columns.json` pins how a table becomes tunes. A table is spreadsheet
cells, a CSV or TSV file, an Excel tab, a Google Sheets tab, or a Markdown
table. Each case has:

- `rows`: the table, as rows of cell text. A row can be shorter than the
  others. The missing cells are empty.
- `text`: a pasted Markdown table, in place of `rows`.
- `instruments`: the instruments that the musician plays.
- `date1904`: `true` when the workbook counts days from 1904. Left out, it
  is `false`.
- `changes`: what the person changes on the Columns page, in order. Left
  out, there are none.
- `expected`: the result after the changes. `headerRow` is the place in
  `rows` of the row that holds the column names, or `null`. The first row is
  0, and empty rows count. `targets` has one target for each column. `tunes`
  holds the tunes of the table in order. With `text`, `rows` are the rows
  that "Read a Markdown table" gives, and `otherTunes` holds the tunes of
  the lines outside the tables. A field that a tune does not list is empty:
  `null`, `[]`, or `{}`.

A tune has its tunings in `tunings` and its capos in `capos`, each by
instrument: `{"guitar": "DADGAD"}` and `{"guitar": 2}`. Only "Tunings that
name their instruments" gives a capo.

The case `list-that-crosstune-exported` holds rows of
`fixtures/export/tunes.csv`. A change to that file changes the case too.

Words such as whitespace, word character, and letter or number mean the
same as for `list.json`. Case matters there, except where a rule says that
it does not. **Folded** means folded with the shared fold
(`fixtures/text/fold.json`).

### Targets

| Target               | Label                 | A tune's value                       |
| -------------------- | --------------------- | ------------------------------------ |
| `title`              | Title                 | Text                                 |
| `alternate_titles`   | Also Known As         | A list of titles                     |
| `status`             | Status                | `known`, `learning`, `want_to_learn` |
| `key`                | Key                   | One of the 17 keys                   |
| `modes`              | Mode                  | A list of modes                      |
| `tuning:INSTRUMENT`  | Such as Violin Tuning | Text in `tunings`, by instrument     |
| `tunings`            | Tunings               | Text and capos, by instrument        |
| `genre`              | Genre                 | Text                                 |
| `tune_type`          | Type                  | Text                                 |
| `time_signature`     | Time Signature        | One of the time signatures           |
| `part_structure`     | Parts                 | Text                                 |
| `composer_names`     | Composer              | A list of names                      |
| `learned_from_names` | Learned From          | A list of names                      |
| `learned_on`         | Learned On            | A date, `YYYY-MM-DD`                 |
| `notes`              | Notes                 | Text                                 |
| `links`              | Link                  | A list of addresses                  |
| `dont_import`        | Don't Import          | None                                 |
| `choose_instrument`  | Choose                | None. The person must choose.        |

`INSTRUMENT` is `violin`, `five_string_banjo`, `tenor_banjo`, `guitar`,
`mandolin`, `bouzouki`, or `mountain_dulcimer`. The label of a tuning is
the instrument's full name in the app and the word Tuning. The hyphen in
`5‑String Banjo Tuning` is U+2011, the non-breaking hyphen, as in the app.

`links` can be the target of several columns, for a table with one column
for videos and one for recordings. `tunings`, `dont_import`, and
`choose_instrument` can be on several columns too. Every other target has one
column at most.

### Limits

A spreadsheet, CSV, TSV, or text file of more than 10,000,000 bytes is
refused before it is read.

A small file or text can hold a very large number of cells, so count them
while they are read. This is so for every table: a workbook, a CSV or TSV
file, pasted cells, and a Markdown table.

| What                                      | Most       |
| ----------------------------------------- | ---------- |
| Cells in a table, or in all tabs together | 1,000,000  |
| Characters in all of these cells          | 20,000,000 |
| Characters in one cell                    | 50,000     |

When a count passes its limit, stop at once with `too_large`, before all rows
are built.

- A row counts as its cells up to its last cell that is not `""`, with the
  empty cells before it. A row with no such cell counts as 0, so a sheet with
  formatting down to its last row still opens.
- The characters are the UTF-16 code units of the text of each cell, before
  "Clean the cells". JavaScript has them as `length`, and Swift as
  `utf16.count`.
- The limit for one cell is there because a cell full of Markdown marks takes
  a very large amount of memory to clean, from a workbook or from text. No
  spreadsheet app needs more: Google Sheets allows 50,000 characters in a
  cell, and Excel allows fewer.
- Never store a long run of empty cells or empty rows just to count it. Keep
  its length, and add the cells when a cell that is not `""` comes after
  them. Never make short rows as long as the longest one. A reader can leave
  out the empty cells at the end of a row, because a missing cell is empty,
  and the empty rows at the end of a table. The test for `delimited.json`
  then leaves them out of `expected` too.
- For cells in text, choose the separator by counting, and build rows only
  for the one that is chosen. Pasted text has these limits only when rules 1
  and 2 of "Choose the separator" are true. Any other pasted text is a list.
- For several Markdown tables, count each row as it is after the tables are
  joined, before the row is built. Many small tables with different names
  give very long rows.

A line of a list has the limit of one cell too, for the same reason: a line of
more than 50,000 characters gives `too_large`.
A list of more than 100,000 lines gives it too, and so does a list that gives
more than 100,000 tunes, because one line can hold many. Count both while the
list is read. All the lines beside the Markdown tables of one text count
together, as one list.

No case has a table over a limit in text, because the file would be too
large. Each app tests these limits with a text that the test builds.

### Read a Markdown table

A package that follows the GitHub Flavored Markdown standard finds the
tables and cuts them into cells: micromark and mdast on the web, and
`swift-markdown` on Apple. No code of the apps does that. The text is
prepared first, because people paste text that the standard alone does not
read as they mean it.

**Prepare the text.** Do these steps in order:

1. Split the text into lines and trim them, as rule 1 of `list.json` does,
   but keep the blank lines. In the standard, an indented table is code.
2. Leave out each fence line: three or more backticks or three or more `~`,
   then optional whitespace and one optional word with no backtick and no
   `~`. The lines between fences stay, also when a fence is not closed. In
   the standard, a table between fences is code.
3. Leave out each line that holds only `|`. One package ends the table there,
   and the other does not.
4. Replace each `|` directly after a `\`, and that `\`, with one character
   that is not in the text. It is not a cut. The packages do not agree on
   `\\|`, and here it is not a cut either.
5. Put an empty line between a line that holds a `|` and a line next to it
   that does not. Without it, a list line above a table hides the table, and
   a heading below a table becomes a tune.
6. Put a `|` in front of each line that holds a `|` and does not start with
   one. Without it, names such as `# | Tune | Key` are a heading, and a row
   such as `1. Lost Girl | G` ends the table.

**Take the tables.** Give the prepared text to the package. A table inside a
list or a quote does not count.

- A table needs a `|` in its line of names. The standard also allows a table
  with one column and no `|`, such as `Tune`, `:--`, and `Lost Girl` on three
  lines. Its lines are ordinary text here, and the rules of `list.json` give
  no tune for `:--`.
- A line that looks like a divider and has another number of cells than the
  line above it is ordinary text. A later divider in the same block of lines
  can still start a table. A client whose package stops looking there gives
  the package the lines again, from the first such line.
- A row keeps all of its cells, also those past the last name. The standard
  leaves these out. A client whose package does so too gives it the lines of
  the table again, below names and a divider with enough cells.
- The text of a cell is what the prepared line has between the `|` before the
  cell and the next `|`, or the end of the line, trimmed. Marks and links stay
  as written: "Clean the cells" reads them. So do not take the text that the
  package makes for display. An empty cell is `""`. In the place of the
  character of step 4, the text has `|`.
- A position that a package gives can be wrong. Use one only where it gives
  this same text.

The first table gives its rows, without its divider. Each later table in the
text is joined to it:

1. A table is as wide as its longest row. A column past the end of the first
   row has no name. Compare names as "Column names" says.
2. From left to right, each column of the later table goes to the first
   column so far that has the same name and that no other column of this
   table has taken.
3. From left to right, each column that is left and that has a known name
   goes to the first column so far that no column of this table has taken
   and whose name has the same target. Use the table of known names, with
   what "Column names" says about `name`, `track`, and `song`. For that,
   look at the names and values of the same table. A row that repeats the
   names of its table gives no values here. The columns so far count as one
   table. Two names of a tuning column have the same target when they
   are for the same instruments, such as `Violin Tuning` and
   `Fiddle Tuning`. `X` alone is not a known name here.
4. Any other column, and every column with no name, becomes a new column at
   the end, with its name in the first row. A cell that a row does not have
   is empty.
5. Add the later table's rows, without its first row and its divider.

So a second table with `Key` before `Tune` puts each value in the right
column, and no column is lost.

**Lines outside the tables.** Read the lines before, between, and after the
tables with the rules of `list.json`. Take them as they are in the pasted
text, without steps 4 to 6. The lines that steps 2 and 3 leave out are not
read. Each group of lines between two tables
is a list of its own, so a heading has no force past a table. Their tunes are
`otherTunes`, in order, and they come after the tunes of the table in the
review. They have the fields of `list.json`. The rules of `needs-ai.json` are
not used for a text with a table.

A heading above a table gives no key and no status to the tunes in the
table. A missing key is easier to correct than a wrong one.

A text with no such table is not a Markdown table. Nothing is left out of it,
and it goes to the next reader as it was pasted.

### Clean the cells

First drop the `'` that an export of Crosstune puts before a cell, so that a
spreadsheet does not read the cell as a formula or a date. A `'` at the start
of a cell is dropped in every column, but only when one of these is after it:

- `=`, `+`, `-`, `@`, a tab, or a line break.
- Two or three numbers with the same sign between them, `/` or `-`, and
  nothing else but whitespace around them: `'2/2` or `'5/1/2019`.

Every other `'` is part of the text, as in the title `'Round the Horn`.

Then read the cell like this. It gives a text and a list of addresses, each
address once.

1. Split the cell on `\r\n`, `\r`, and `\n`. Do steps 2 and 3 for each
   line alone.
2. Apply rules 2 and 3 of "Read the lines": set the addresses aside and
   remove the Markdown marks. When "Read the tunes" reads a cell of the
   `title` column, and only then, apply rule 4 too, so `1. Lost Girl`
   becomes `Lost Girl`.
3. Take the addresses out, as "Take an address out" says, and trim. A line
   has no text when nothing is left but whitespace, separators, `.`, `?`,
   `*`, `_`, `~`, and `=`.
4. Join the texts of the lines with one space. When "Read the tunes" reads
   `alternate_titles`, `composer_names`, or `learned_from_names`, join them
   with a line break.

A cell is **empty** when it has no text and no address. So `-` and
`?` are empty, but `✓` and `n/a` are texts.

Then remove every row in which all cells are empty. Every column stays,
also an empty one. There are as many columns as the longest row that is
left has cells, up to its last cell that is not empty. With no row left,
`headerRow` is `null`, and `targets` and `tunes` are empty.

### Column names

To compare a name, fold the cell's text, replace each run of characters
that are not a letter or number with one space, and trim. So
`Learned-from:` is `learned from`, and `5-String Banjo` is
`5 string banjo`. These are the known names:

| Target               | Names                                                                                                                                                                                                              |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `title`              | `title`, `titles`, `tune`, `tunes`, `tune name`, `tune title`, `name`, `name of tune`, `name of the tune`, `song`, `songs`, `song name`, `song title`, `track`, `track name`, `track title`                        |
| `alternate_titles`   | `also known as`, `aka`, `a k a`, `alternate title`, `alternate titles`, `alternate name`, `alternate names`, `alternative title`, `alternative titles`, `other name`, `other names`, `other title`, `other titles` |
| `status`             | `status`, `learning status`, `progress`                                                                                                                                                                            |
| `key`                | `key`, `keys`, `tune key`                                                                                                                                                                                          |
| `modes`              | `mode`, `modes`                                                                                                                                                                                                    |
| `genre`              | `genre`, `style`                                                                                                                                                                                                   |
| `tune_type`          | `type`, `tune type`, `rhythm`                                                                                                                                                                                      |
| `time_signature`     | `time signature`, `time sig`, `meter`                                                                                                                                                                              |
| `part_structure`     | `parts`, `part structure`, `structure`, `form`                                                                                                                                                                     |
| `composer_names`     | `composer`, `composers`, `composed by`, `written by`                                                                                                                                                               |
| `learned_from_names` | `learned from`, `got it from`, `got from`, `source`, `sources`, `from`                                                                                                                                             |
| `learned_on`         | `learned on`, `date learned`, `learned date`, `when learned`                                                                                                                                                       |
| `notes`              | `note`, `notes`, `comment`, `comments`, `remarks`                                                                                                                                                                  |
| `links`              | `link`, `links`, `url`, `urls`                                                                                                                                                                                     |

A tuning column has one of these names, where `X` is a word for an
instrument: `tuning`, `tunings`, `X tuning`, `X tunings`, `tuning X`,
`tunings X`, `tuning for X`, `tunings for X`, or `X` alone.

| Word for an instrument                          | Instrument                           |
| ----------------------------------------------- | ------------------------------------ |
| `violin`, `fiddle`                              | `violin`                             |
| `5 string banjo`, `five string banjo`           | `five_string_banjo`                  |
| `tenor banjo`                                   | `tenor_banjo`                        |
| `banjo`                                         | `five_string_banjo` or `tenor_banjo` |
| `guitar`                                        | `guitar`                             |
| `mandolin`                                      | `mandolin`                           |
| `bouzouki`                                      | `bouzouki`                           |
| `mountain dulcimer`, `lap dulcimer`, `dulcimer` | `mountain_dulcimer`                  |

There are no other names. Four things change what a name means:

- `X` alone is a tuning column only when more than half of the column's
  values are tunings of an instrument that `X` means. A value is one when
  "Tunings of an instrument" gives a tuning for it, so `Sawmill` counts in a
  column named `Banjo`. Otherwise the name is not known.
- `name`, `track`, and `song` do not always mean `title`, because a sheet
  can hold the names of people or the numbers of tracks. When one of them
  does not mean `title`, the name is not known.
    - `song` means `title` only when no other column has a name of `title`
      other than these three.
    - `track` means `title` only when no other column has a name of `title`
      other than `name` and `track`, and more than half of the column's
      values have two letters (General_Category L) next to each
      other. So `A1` and `B2` are the numbers of tracks.
    - `name` means `title` only when no other column has a name of `title`
      other than `name` and `track`, and no column named `track` means
      `title`.
- `source` and `sources` mean `links` when more than half of the column's
  values are only links.
- A cell with no letter or number is no name.

**The row with the names.** The first row of a Markdown table always holds
the names, unless it is empty and was removed. For a Markdown table with an
empty first row, and for any other table, use the first of these that finds
a row:

1. Of the first 10 rows that are not empty, the first that has a known name
   for `title` in one cell and any known name in another cell.
2. If all cells that are not empty are in one column: of the first 10 rows
   that are not empty, the first whose cell is a known name for `title`.
3. The first row that is not empty, when at least one of its cells is a
   known name. `song` does not count here when its column has another cell
   with the same name, because Song is also a type of tune.

In all three, `name`, `track`, and `song` count as names for `title`, and a
word for an instrument alone does not count. If no row is found, no row holds
names. So a line such as `My Tunes 2024` above the names is left out, and a
tune with the title `Notes` further down stays a tune.

### Choose the targets

The **values** of a column are its cells that are not empty and that are
below the row with the names. With no such row, they are all of its cells
that are not empty. A row that repeats the names, as "Read the tunes" says,
gives no values. More than half means that two times the number is
greater than the number of values, so a column with no values never has more
than half. Do these steps in order. Each step takes the columns that have no
target yet, from left to right.

1. **Names.** When a row holds the names, give each column with a known name
   its target. Mark a column named `tuning`, `tunings`, or for a
   `banjo` as a tuning column with no instrument. If a column to the left
   has the same target, and it is not `links`, this column becomes
   `dont_import`.
2. **Values.** Give each column whose name is missing or not known the
   first target in the next table that fits more than half of its values.
   If another column has the target, and it is not `links`, this column
   becomes `dont_import`.
3. **Title.** If no column has the target `title`, look at the columns that
   steps 1 and 2 did not recognize. A column named `track` does not count
   here. Any other column counts when more than half of
   its values have a letter (General_Category L), and not more than half
   are a key. Take the one with the most different folded texts, and the
   first of these when several have the same number. It becomes `title`.
4. **Instruments.** A tuning column with no instrument becomes `tunings` when
   it has values and all of them are "Tunings that name their instruments".
   Give each other one its target, as "Choose the instrument" says.
5. Every other column becomes `dont_import`.

| Target           | A value fits when                                                                     |
| ---------------- | ------------------------------------------------------------------------------------- |
| `links`          | It is only links: it has an address and no text                                       |
| A tuning column  | It is a tuning in letters, for any instrument, and the column's name is not `X` alone |
| `status`         | "Read the values" gives a status                                                      |
| `modes`          | "Read the values" gives modes                                                         |
| `time_signature` | "Read the values" gives a time signature                                              |
| `key`            | "Read the values" gives a key, and the column has no name                             |

The key is last and needs a column with no name, because a column such as
`Section` can hold `A` and `B` too. No other target comes from values.

The name of a service, such as `YouTube` or `Spotify`, is not a known name.
Such a column becomes `links` through its values, so there is no list of
services to keep. When its values are not links, such as `yes`, it does not
become `links`.

With no `title` column, the table gives no tunes until the person chooses
one.

### Choose the instrument

The possible instruments are all seven, or the two banjos for a column
named `banjo`. An instrument **fits** when it has every known tuning in the
column. A value is a known tuning when "Tunings of an instrument" gives a
tuning for at least one possible instrument. Values that are not known
tunings do not count here. If the column has no known tuning, every
possible instrument fits.

1. If the column has no values, the target is `dont_import`.
2. If exactly one of the musician's instruments fits, take it.
3. If none of them fits, and exactly one possible instrument fits, take that
   one.
4. Otherwise the target is `choose_instrument`.

If another column already has the tuning of the instrument taken, the
target is `choose_instrument` too.

### Tunings of an instrument

These are the tunings that the app suggests. A tune holds the whole text,
such as `Cross A (AEAE)`.

| Instrument          | Tunings                                                                                                        |
| ------------------- | -------------------------------------------------------------------------------------------------------------- |
| `violin`            | `Standard (GDAE)`, `Cross A (AEAE)`, `Cross G (GDGD)`, `High Bass (ADAE)`, `Calico (AEAC#)`, `Dead Man (DDAD)` |
| `five_string_banjo` | `Open G (gDGBD)`, `Standard C (gCGBD)`, `Double C (gCGCD)`, `Sawmill (gDGCD)`, `Double D (aDADE)`              |
| `tenor_banjo`       | `Irish (GDAE)`, `Standard (CGDA)`                                                                              |
| `guitar`            | `Standard (EADGBE)`, `DADGAD`, `Drop D (DADGBE)`, `Open D (DADF#AD)`, `Open G (DGDGBD)`                        |
| `mandolin`          | `Standard (GDAE)`, `Cross A (AEAE)`, `Cross G (GDGD)`                                                          |
| `bouzouki`          | `GDAD`, `GDAE`, `ADAD`, `ADAE`                                                                                 |
| `mountain_dulcimer` | `DAd`, `DAA`, `DAG`, `DAC`                                                                                     |

A tuning **in letters** is the letters of a tuning. Whitespace and `-`
before, between, and after the letters do not count, so `AE-AE` and `-AEAE`
are `AEAE`. No other separator is left out. `♯` is the same as
`#`. Case does not matter for four or more strings. Three strings must have
the same case as in the table.

To read a text for one instrument, replace each `(`, `)`, `[`, and `]` with
a space, and trim. The text gives a tuning of that instrument when what is
left is the letters, the name, or the name, whitespace, and the letters.
Case does not matter for a name. So `Standard` in a violin column gives
`Standard (GDAE)`, and in a guitar column `Standard (EADGBE)`.

### Tunings that name their instruments

A cell of a tuning column can say which instruments its tunings are for, as
an export of Crosstune does: `Violin: Cross A (AEAE); Guitar: DADGAD, capo 2`.
Split the text at `;` and at each line break, before "Clean the cells" joins
its lines. Trim each part, and drop the empty ones. A part **names its
instrument** when the text before its first `:` is a word for an instrument,
compared as "Column names" says. When no part does, join the lines and read
the cell as any other tuning. When at least one part does, read it by these
rules, whatever instrument the column has:

1. The rest of the part, trimmed, can end with a capo: `capo`, optional
   whitespace, and digits. The capo is alone, or it comes after whitespace or
   after a `,` with optional whitespace around it. Case does not matter.
2. What is left is the tuning, read as in "Read the values". A part has a
   tuning, a capo, or both, and they go to the instrument that it names.
3. `Banjo` alone is the instrument that "Choose the instrument" takes for a
   column named `banjo` that has this tuning as its only value. With only a
   capo, that column has no known tuning.
4. A part goes to `not_imported` whole when it names no instrument, has
   nothing after the `:`, or names a banjo that rule 3 does not settle. It
   also goes there when its tuning is over the limit, or when its capo is not
   1 to 12 or is for the violin, which has none.

The first value of a row for an instrument is kept, in the order of the
columns. A later one for the same instrument, from a part or a whole cell,
goes to `not_imported`. In a `tunings` column, a cell in which no part names
an instrument goes there too.

### Changes by the person

A change is `{"column": 1, "target": "notes"}`, where the first column is
0, or `{"columnNames": false}`, the switch First Row Is Column Names.

- When the person gives a column a target that another column has, the other
  column becomes `dont_import`. This is not so for `links`, `tunings`,
  `choose_instrument`, and `dont_import`, which several columns can have.
- With the switch off, `headerRow` is `null`, and every row can give a tune,
  also the rows that were above the names.
- With the switch on, `headerRow` is the row that "The row with the names"
  finds. If it finds none, `headerRow` is the first row that is not empty.
- The switch changes no target.

### Read the tunes

Each row gives one tune, in order. The row with the names and the rows above
it give none, and no note. A row also gives none in these two cases:

- It repeats the names: it is below the row with the names, and each of its
  cells has the same folded text and the same addresses as the cell above it
  in that row. A long sheet can repeat its names on every page. This holds
  only when the row with the names has two or more cells that are not empty.
  So in a sheet with the one column `Song`, a tune with the title `Song`
  stays a tune.
- Every cell with a target other than `dont_import` and `choose_instrument`
  is empty. Read the title cell with rule 4 first, as "Clean the cells"
  says, so a title cell that holds only `1.` or `#3` is empty.

Nothing else is left out:

- A row with values and no title gives a tune with the title `""`, and the
  person must add one.
- A table has no headings. A row that holds only `D tunes` is a tune with
  that title.
- A title is the whole text of its cell. It is not split at ` / `, and a key
  at its end stays. It is not cut here, whatever its length.

A value that cannot be used goes to the tune's `not_imported`, as the
target's label, one space, and the value: `Key H`. The value is the text of
the cell, with one space in place of each line break. The notes are in the
order of the columns. Nothing goes there from a column that is
`dont_import` or `choose_instrument`.

### Read the values

Each value is read as its target says. When nothing fits, the whole text
goes to `not_imported`. Never use one part of a value and drop another
without a note.

- `status`: a status form from the table in "Headings", those of the last
  column too. Case does not matter.
- `key`: a key as a heading can hold it, so case does not matter. `Em`
  gives the key `E` and the mode `minor`. Two keys, such as `A/D`, are not
  a key.
- `modes`: one to four mode words, with `,`, `;`, `/`, or `&` between them
  and optional whitespace around these. They stay in order, with repeats,
  because each can be the mode of one part. Case does not matter. The
  letter `m` alone is not a mode here, and `other` is not one. Every mode can
  have the letter of its part and a `:` before it, with optional whitespace
  around the `:`. The letters are then `A`, `B`, `C`, and `D` in that order,
  and `Other` is a mode too: `A: Mixolydian; B: Other`.
- A tuning: a cell with "Tunings that name their instruments" is read as
  that section says. Else the tuning that "Tunings of an instrument" gives.
  Any other text is kept as written, because musicians use more tunings than
  the app suggests.
- `genre`, `tune_type`, and `part_structure`: the text.
- `time_signature`: `4/4`, `2/4`, `2/2`, `3/4`, `3/2`, `6/8`, `9/8`, or
  `12/8`, with optional whitespace around the `/`.
- `alternate_titles`: split at `;`, at line breaks, and at ` / `. Trim each
  part and drop one with no letter or number. A comma does not split. Drop
  a title that folds the same as the tune's title or as an earlier one.
- `composer_names` and `learned_from_names`: tidy the text as `tidy` in
  `fixtures/names` does. A joining word such as `and` does not split.
- `learned_on`: a date, as "Dates" says.
- `notes`: the cell as written, with none of the changes of "Clean the
  cells", except that the `'` of an export is dropped, each line break
  becomes `\n`, and the whole is trimmed. Addresses in it stay in it.

**Key and mode together.** When the key cell gives a mode and the `modes`
cell gives modes, the `modes` cell is used. If the two differ, the text of
the key cell also goes to `not_imported`. The key itself is used.

**Links.** The links of a tune are the addresses of its title cell, then
those of its `links` cells, in the order of the columns. The same address is
listed once, also when it is in two cells. Any text in a `links` cell goes
to `not_imported`, with or without an address beside it. An address in any
other cell, except `notes`, goes to `not_imported` too, after the cell's own
note if it has one: `Learned From https://example.com/1`.

**Limits.** Count in code points. A value over its limit goes to
`not_imported` whole. It is never cut.

| Target                                           | Longest value      | Most values |
| ------------------------------------------------ | ------------------ | ----------- |
| A tuning, `genre`, `tune_type`, `part_structure` | 100                |             |
| `alternate_titles`                               | 200 for each one   | 50          |
| `composer_names`, `learned_from_names`           | 200 for each one   | 50          |
| `notes`                                          | 20,000             |             |
| `links`                                          | 2,048 for each one |             |

In a list, a value over the limit goes to `not_imported` alone, and the
others are used. Then the values after the 50th go there, each with its own
note. All the notes of a cell stay in the order of its values. The cases do
not reach the limit of `notes`.

An address over the limit in a title cell goes to `not_imported` with the
label Link, at the place of the title column: `Link https://example.com/1`.

### Dates

A date has one of these forms. Digits are `0` to `9`. A day and a month
have one or two digits, and a year has four.

- `YYYY-MM-DD`, `YYYY/MM/DD`, or `YYYY.MM.DD`.
- Two numbers and a year with the same sign between them, `/`, `-`, or `.`:
  `5/13/2019`. "The order of day and month" says how to read it.
- A day, a month name, and a year, with whitespace in both places or one `-`
  in both places: `13 May 2019` or `13-May-2019`. `13 May-2019` is not a
  date.
- A month name, whitespace, a day, and a year: `May 13, 2019`. Between the
  day and the year is whitespace, or one `,` with optional whitespace on
  each side. So `May 13 2019` and `May 13,2019` are dates too.
- A number of days, as spreadsheets store a date: five digits, then an
  optional `.` and more digits. Drop the part after the `.`, which is the
  time. With `date1904` false, the date is that many days after
  1899-12-30. With `date1904` true, it is that many days after 1904-01-01.

A month name is the English name or its first three letters, with an
optional `.` after the three letters. `Sept` is also September. Case does
not matter.

The date must exist, and its year must be 1900 to 2099. Anything else goes
to `not_imported`: a month and a year, a year of two digits, or a number that
is not a date. A year alone, such as `2019`, is never a date, whether the
cell holds text or a number. As a number of days, it would be a day in 1905.
That is why a number must have five digits.

Excel counts a day in 1900 that did not exist. Every number of five digits is
after that day, so counting from 1899-12-30 is right.

A number is a date only in a `learned_on` column. Everywhere else it is
text.

**The order of day and month.** Look at every value of the column that has
the form of two numbers and a year. A value is a date in one order only when
it is a real date with the day first and not with the month first, or the
other way around. `13/5/2019` is one with the day first, and `5/13/2019` is
one with the month first.

1. Read a value that is a date in one order only in that order.
2. Read a value with two equal numbers, such as `5/5/2019`, as it is.
3. Any other value, such as `5/1/2019`, needs the column. If the column has
   dates in one order only and they all have the same order, read it in that
   order. If they have both orders, or if there are none, it goes to
   `not_imported`.

The sign between the numbers makes no difference to the order.

## text-files.json

`text-files.json` pins how the bytes of a `.csv`, `.tsv`, or `.txt` file
become text. Each case has the `bytes` of a file in Base64, and the `text`.
`delimited.json` says how to read the text, and "Limits" in `columns.json`
says how large the file can be.

1. A byte-order mark at the start decides when there is one: `EF BB BF` is
   UTF-8, `FF FE` is UTF-16LE, and `FE FF` is UTF-16BE. The mark is not part
   of the text. Bytes that are not valid become U+FFFD, as the UTF-8 and
   UTF-16 decoders of the WHATWG Encoding Standard say.
2. With no mark, the file is UTF-8 when all of its bytes are valid UTF-8.
3. Otherwise the whole file is Windows-1252, which Excel on Windows writes.
   Use the windows-1252 table of the WHATWG Encoding Standard. In it, the
   five bytes that Windows-1252 does not define, `81`, `8D`, `8F`, `90`, and
   `9D`, become the characters with the same numbers, U+0081 to U+009D. So
   every byte gives one character, and none is an error.

## delimited.json

`delimited.json` pins how text is cut into rows and cells. Each case has a
`text` and a `from`. `file` is the text of a `.csv` or `.tsv` file, whatever
its name ends with. `paste` is a pasted text or the text of a `.txt` file.
`expected` is the `rows`, or `null` when a pasted text is not a table.

For a pasted text, look for a Markdown table first, as `columns.json` says.
If there is none, use the rules here. If they give `null`, the text is a
list. A file is always a table.

### Cut the text

Remove one U+FEFF from the start of the text, and replace each U+0000 as
"Read the lines" in `list.json` says. Then read the cells from left
to right with one separator:

- A cell is **quoted** when it starts with `"`, after optional spaces
  (U+0020), and has a closing quote. To find the closing quote, go through
  the text after the first `"`. Two quotes together are one quote in the
  cell. The first quote that is not one of two is the closing quote, but
  only when the separator, a line break, or the end of the text comes after
  it, with optional spaces before that.
- The value of a quoted cell is the text between the two quotes, with `"`
  for each `""` and `\n` for each `\r\n` or `\r`. It can hold separators and
  line breaks. The spaces outside the quotes are left out.
- Any other cell is ordinary text up to the next separator, line break, or
  the end. Every character in it stays, quotes and spaces included. So a
  quote with no closing quote changes only its own cell, and
  `"Big" Sandy River` keeps its quotes.
- A line break is `\r\n`, `\r`, or `\n`. It ends the row. A line break at the
  end of the text starts no row after it, and a last line needs none.

A blank line is a row with one empty cell, `[""]`. Rows keep their own
lengths. An empty text has no rows. "Limits" in `columns.json` says how many
cells and characters a table can have.

### Choose the separator

A separator **fits** when more than half of the rows that it gives have two
or more cells. Leave out the rows whose cells hold only whitespace. More than
half means that two times the number is greater than the number of rows.

- **File**: try the tab, `;`, and `,`. If one or more of those that fit cut
  the first row with text into two or more cells, keep only these. A quoted
  note can hold many `;` and line breaks, but the names of the columns
  seldom do. Then take the one that gives the most rows with two or more
  cells. When several give the same number, take the first in this order.
  When none fits, each row has one cell: cut the text by the same rules with
  no separator.
- **Paste**: only the tab can be the separator, because a list can hold
  commas. Cells copied from a spreadsheet have tabs between them, also
  beside empty cells. A cell is **filled** when it holds more than whitespace
  or one marker (rule 6 of `plain-list.json`). The text is a table when all
  three of these are true, and otherwise it is not a table:
    1. The tab fits.
    2. At least one row has two filled cells. So a numbered list with a tab
       after each number is a list.
    3. No row is a heading, or "The row with the names" in `columns.json`
       finds a row with two or more filled cells. A row is a heading when it
       has one filled cell, and that cell is one line that is a heading by
       the rules of `list.json`. So a list with `Key of G:` above lines with
       tabs stays a list. A sheet with `D tunes` above its column names is a
       table.

## workbooks.json

`workbooks.json` pins how the bytes of an Excel file become tabs of cells.
Each case names a `file` in `workbooks/`. `expected` holds the `tabs` in
order, each with its `name` and `rows`, and `date1904`. For a file that is
refused, `expected` holds only the `error`:

| Error                | Meaning                                                     |
| -------------------- | ----------------------------------------------------------- |
| `password_protected` | The workbook needs a password                               |
| `not_a_workbook`     | Not an `.xlsx` file, or a damaged one                       |
| `too_large`          | It unpacks to too many bytes, or has too many cells or text |

A file that breaks more than one rule can give the error of any of them.

`scripts/import_workbooks.py` makes every file in `workbooks/`. To change
one, change the script and run `uv run scripts/import_workbooks.py` from
the root. The files hold invented lists.

### Open the file

1. A file that starts with the bytes `D0 CF 11 E0 A1 B1 1A E1` is a compound
   file. If the name `EncryptedPackage` in UTF-16LE is anywhere in its
   bytes, the error is `password_protected`. Otherwise it is
   `not_a_workbook`. An old `.xls` file is one of these, also when it has a
   password.
2. Any other file must be a zip file with a complete central directory. Take
   the names, sizes, and places of the parts from the central directory. A
   part is stored or deflated.
3. Find the parts to read, as "Find the parts" says, and unpack only these.
   Count the bytes that come out of all of them together, each part once.
   When the count passes 50,000,000, stop at once with `too_large`. Never
   use the size that a part declares in place of this count: it can be
   false.

Anything that these rules cannot read gives `not_a_workbook`: a missing
part that the workbook names, another way to compress a part, XML that is
not well formed, or a part that holds a `<!DOCTYPE`. An entity in a
`<!DOCTYPE` can fill the memory, so refuse the part before it is parsed.

### Find the parts

Compare XML elements by their local name, with any prefix. Compare part
names without regard to case. Read each `\` in the name of a part in the zip
file as `/`. A `.rels` part lists relationships, each with an `Id`, a
`Type`, and a `Target`. A target that starts with `/` counts from the root
of the zip file. Any other target counts from the folder of the part that
the relationships belong to, and it can hold `..`. Compare only the end of a
`Type`, because there are two forms of its start.

1. In `_rels/.rels`, the first relationship whose `Type` ends with
   `/officeDocument` names the workbook part.
2. The workbook part must have the root element `workbook`. Its
   relationships are in the folder `_rels` beside it, in the part with its
   name and `.rels`, such as `xl/_rels/workbook.xml.rels`.
3. `date1904` is `true` when the element `workbookPr` has the attribute
   `date1904` with the value `1` or `true`.
4. Each `sheet` in `sheets` is a tab. Its `id` attribute in the
   relationships namespace gives the relationship of its part. Leave out a
   tab whose `state` is `hidden` or `veryHidden`, and one whose relationship
   `Type` does not end with `/worksheet`, such as a chart. Their parts are
   not unpacked.
5. The relationship whose `Type` ends with `/sharedStrings` names the shared
   strings. A workbook can have none.

A workbook with no tab left gives `not_a_workbook`. A tab with no values
stays, with no rows.

### Read the cells

Each `row` in `sheetData` gives one row, in the order of the part. Hidden
rows and columns are read. A `c` element is a cell. The letters in its `r`
attribute give its column. A cell with no `r` is in the column after the
cell before it, or in the first column. A cell that is not in the file is
`""`, so a gap in a row keeps the later cells in their columns. A cell past
column `IV`, the 256th, is left out.

A row ends at its last cell that is not `""`. A row with no such cell is
left out, so an empty first row is not a row.

The attribute `t` gives the kind of the cell. `v` and `is` are elements in
it. A formula in `f` is never read, only the result that is saved in `v`.

| `t`          | The text of the cell                                      |
| ------------ | --------------------------------------------------------- |
| None, or `n` | The number in `v`, as "Numbers" says                      |
| `s`          | The shared string whose number is in `v`. The first is 0  |
| `inlineStr`  | The string in `is`                                        |
| `str`        | `v` as text                                               |
| `b`          | `TRUE` when `v` is `1`, `FALSE` when it is `0`            |
| `d`          | `v` up to the letter `T`, or all of it when there is none |
| `e`          | `""`, because an error such as `#REF!` is no value        |

In a cell of the kind `b`, `v` can also be the word `true` for `1`, or
`false` for `0`. Case does not matter. Any other `v` there gives `""`.

In a cell with no `t`, or of the kind `n`, `s`, or `b`, whitespace around the
text of `v` does not count. In `str` it stays.

A cell with no `v` and no `is` is `""`. So is a cell of the kind `s` with an
empty `v`, and a cell whose text is only whitespace. Whitespace around the
text of a string stays. Any other `v` of the kind `s` that is not a number in
the list of shared strings gives `not_a_workbook`.

**Limits.** "Limits" in `columns.json` says how many cells and characters a
workbook can have. Count the cells of a part again for each tab that names
it. This is not so for the bytes, which count once for each part. A shared
string counts each time that a cell uses it. The characters of a cell are
those of its text, as the table above gives it. A workbook with more than
1,000,000 shared strings gives `too_large` too, because its cells cannot use
more.

An app can also give `too_large` for a file or text that only a person who
wants to harm the reader makes, when its XML, zip, or Markdown package needs
that. It never refuses less than these numbers for such a reason:

- More than 256 attributes on one element, more than 1,000 namespace
  declarations in a part without the first two of each element, a namespace
  name of more than 255 characters, or elements more than 100 deep.
- More than 10,000,000 characters in the CDATA sections of one part.
- More than 10,000 entries in the zip file, or a part to read whose name has
  more than 255 bytes.
- More than 1,000,000 cells in the lines of names of all Markdown tables of
  one text, or more than 500,000 cells missing at the ends of their rows.
- More than 1,000,000 cells in all Markdown tables of one text, with the
  empty cells at the ends of their rows.

**Strings.** A shared string is an `si` element. The text of an `si` or `is`
element is the text of each `t` in it, joined with nothing between: a `t`
directly in it, or a `t` in an `r` directly in it. So rich text gives its
plain text. The text in `rPh`, a reading aid for Japanese, is left out.

In a `t`, and in a `v` of the kind `str`, `_xHHHH_` with four hexadecimal
digits is the UTF-16 code unit with that number. Two of them can make one
character, such as an emoji. A surrogate with no partner becomes U+FFFD,
because the server refuses it. Then each `\r\n` and `\r` becomes `\n`.

**Numbers.** A person sees the number, not how the file stores it. Read `v`
as a 64-bit floating point number and round it to 15 significant digits,
half away from zero. Round the exact value of that floating point number,
not the digits in the file. Write all of its digits, with a `.` only when
there is a part after it, no zeros at the end of that part, and never an
exponent. So `5.0` gives `5`, `0.30000000000000004` gives `0.3`, and
`1E-3` gives `0.001`. Zero is `0`, with no sign. The cell's number format is
not used, so a date gives its number of days. A `v` that is not a number
stays as written.

## same-name.json

`same-name.json` pins which rows of a review ask whether they are the same
tune as another. A title never identifies a tune, so nothing is decided
without an answer. Each case has:

- `catalog`: the tunes that the musician has, archived ones too.
- `rows`: the rows of the review, in order. `included` is `false` for a row
  that the person unchecked. Left out, it is `true`. Another field that is
  left out is empty. `tuning` is a tuning with no instrument yet, and
  `tunings` holds one for each instrument. Its `capos` are not compared.
- `answers`: the answers given so far, by the `id` of the row. An answer is
  `{"kind": "merge", "with": "t1"}` or `{"kind": "keepBoth"}`. Left out,
  there are none.
- `mergeAll`: `true` when the person then chooses Merge All.
- `expected`: the questions, in the order of the rows. A question has its
  `row`, its candidates in `with`, and its `answer`, or `null`. A candidate
  has an `id`, `from` (`catalog` or `list`), and `archived`, which is
  `false` for a row.

### Same name

The names of a tune or row are its title and its alternate titles, each cut
to its first 200 code points and folded. A name that folds to nothing is no
name. Two have the **same name** when any name of one is equal to any name
of the other.

### Told apart

Only these details tell two rows apart, and only when both rows have a value
and the values differ:

| Detail                         | Two values differ when            |
| ------------------------------ | --------------------------------- |
| `key`                          | The text is not equal             |
| `modes`                        | The lists are not equal, in order |
| `tuning`                       | The folded texts are not equal    |
| `tunings`, for each instrument | The folded texts are not equal    |
| `tune_type`                    | The folded texts are not equal    |

One detail is enough. A `tuning` is never compared with a value in
`tunings`, and the tunings of two instruments are never compared. Status,
genre, Learned From, performer, links, and every other field never tell two
rows apart.

These details never tell a row apart from a catalog tune. A row with the
same name as a catalog tune always asks.

### Find the questions

Take the included rows in order. Keep a list of the **tunes to add**. It
starts empty. For each row:

1. Its candidates are every catalog tune with the same name, in catalog
   order, then every tune to add that has the same name and that is not told
   apart from it, in order. A catalog tune that the row's `merge` answer
   names is a candidate too, in its place in catalog order, also when its
   name is different. So a tune that a sync renames keeps its answer: the
   person chose the tune, not its name.
2. If there are no candidates, the row asks nothing. Add it to the tunes to
   add.
3. Otherwise the row has a question. Its answer is the one in `answers`. A
   `merge` with something that is not a candidate is no answer.
4. If the answer is `merge` with a tune to add, that tune takes the values of
   the row, as `merge.json` says. If the answer is `merge`, the tune or the
   catalog tune also takes the row's names, for the rows after this one. If
   there is no answer, or it is `keepBoth`, add the row to the tunes to add.

An unchecked row asks nothing, is never a candidate, and its answer is not
used. So of three rows with one title, the second asks about the first, and
the third asks about both. When the second is merged into the first, the
third asks only about the first.

A `keepBoth` answer stays while the row has a question. The client removes
an answer in three cases, so that the person is asked again:

- The person edits the title of the row. Any answer is removed.
- The person unchecks the row. Any answer is removed, so a row that is
  checked again is like one with no answer yet.
- A catalog tune becomes a candidate after the person answered, for example
  because a sync brought it. A `keepBoth` answer is removed, because it says
  nothing about a tune that the person did not see. A `merge` answer stays,
  because it names its tune.

When the catalog tune of a `merge` answer is deleted while its row is
checked, the row has lost its answer and can become a new tune. So the first
press of Add after that writes nothing and says that the tune is gone. The
next press adds the tunes, if no question is open. A new answer or an edited
title for the row settles it, and nothing is said. While the row is
unchecked, nothing is said either.

### Merge All

Merge All takes the rows in the same order. At step 3, a row with exactly
one candidate gets the answer `merge` with it, in place of any answer that
it had. A row with more than one candidate keeps the answer that it had, or
none. Each answer is used before the next row is read.

## merge.json

`merge.json` pins what a merge changes. Each case has the tune `before`, the
`row` that is merged into it, and the tune `after`. A field that is left out
is empty. `into` is `catalog` for a tune that the musician has, or `list`
for an earlier row of the same review.

A merge fills only what is empty and adds missing links. It never changes a
filled value or a title. A value is empty when it is `null`, a text with
only whitespace, or a list with nothing in it.

1. Fill each of these fields when it is empty before and the row has a
   value: `genre`, `tune_type`, `time_signature`, `part_structure`,
   `composer_names`, `learned_from_names`, `learned_on`, and `notes`. A list
   is filled whole or not at all. It never gains a part of the row's list.
2. Fill `alternate_titles` in the same way, without a title that folds the
   same as the tune's title. The row's own title is not added to them.
3. Fill the key and the mode as the next table says.
4. Fill the tuning of each instrument that has none. The tunings of the other
   instruments stay, and so does a capo. Fill the capo of an instrument only
   when it had no tuning and no capo before, because a capo belongs to its
   tuning.
5. Fill `status` when it is empty. A catalog tune always has a status, so
   this changes only an earlier row.
6. Add each link of the row that the tune does not have, at the end, in
   order.
7. Set `archived` to `false`.

| The tune has     | What the merge fills                                         |
| ---------------- | ------------------------------------------------------------ |
| No key, no mode  | The row's key and modes together                             |
| A key, no mode   | The row's modes, only when the row has the same key          |
| A mode, no key   | The row's key, only when the row has the same modes in order |
| A key and a mode | Nothing                                                      |

So a tune in A does not get a mode from a row in G minor, or from a row that
gives a mode and no key. A tune that is only minor does not get a key from a
row that gives A and no mode.

**The same link.** Two links are the same when the link detection
(`fixtures/link-detection`) gives both the same `provider` and the same
`provider_ref`. A link with no `provider_ref` is the same only as a link with
the same `url` there, which is the address that the app stores. Case does not
matter in `http://` and `https://` at the start, and it matters in the rest
of the address. An added link is in `after` as the row has it, because the
app makes it the stored address when it saves the link. Compare it with the
links that were added before it too.

**Into an earlier row.** The rules are the same. Three fields that only a row
has follow them too: `performer` and `tuning` are filled when they are empty,
and the row's `not_imported` notes are added at the end. In a row, `tunings`
holds the text for each instrument, and `capos` holds the capos. In a catalog
tune, `tunings` holds the stored `tuning` and `capo`. After a merge, when the
`tuning` of a row gets an instrument that has a tuning in `tunings`, the one in
`tunings` stays. The `tuning` is dropped, with no note, when that text is its
letters or gives a tuning of the instrument with those letters ("Tunings of an
instrument"), as `Cross A (AEAE)` does for `AEAE`. Any other `tuning` goes to
`not_imported` with the instrument's label: `Violin Tuning GDGD`.

## playlist-links.json

`playlist-links.json` pins which pasted links are a playlist that Crosstune
can read. Each case is an `input` and `expected`: `null`, or the `provider`,
`apple_music` or `tidal`. The API, the web client, and the Apple app must
produce the same values.

Trim the link first, with the whitespace of `list.json`. A playlist link
then starts with `http://` or `https://`. `www.` or `m.` in front
of a host, a `/` at the end of the path, a query, and a fragment do not
matter. Case does not matter in the scheme and the host. The words in a path
are in small letters. A path holds only what the table says and that final
`/`.

| `provider`    | Host                            | Path                                                              |
| ------------- | ------------------------------- | ----------------------------------------------------------------- |
| `apple_music` | `music.apple.com`               | An optional storefront, `/playlist/`, an optional name, and an ID |
| `tidal`       | `tidal.com`, `listen.tidal.com` | An optional `/browse`, `/playlist/`, and a UUID                   |

- A storefront is `/` and two letters, such as `/us`.
- A name is one part of a path, with no `/` in it.
- An Apple Music ID is `pl.` and then letters `a` to `z` and `A` to `Z`,
  digits, or hyphens.
- A UUID is hex digits in groups of 8, 4, 4, 4, and 12, with hyphens
  between them. Case does not matter.

Every other link is no playlist: an album or a song of these services, a
playlist of any other service, Spotify included, a link with no scheme, and
other hosts, such as an embed host or `geo.music.apple.com`. An address
with a port, or with a name or password in front of the host, is no
playlist.
