---
layout: ../../../layouts/Legal.astro
title: Paste a song list
description: Copy a song list, spreadsheet cells, or links to tracks, and paste them into Crosstune.
path: /help/import/paste
---

# Paste a song list

You can copy a song list from a notes app, a document, an email, or a spreadsheet, and paste it into Crosstune. You can also paste links to tracks.

1. Copy your list.
2. [Start an import](/help/import#start-an-import), then choose **Paste**.
3. Paste your list and choose **Continue**.
4. [Check the tunes](/help/import#check-the-tunes) and add them.

## Lists

Your list does not need to be tidy, but it is best to put each tune on its own line. Bullets, numbers, checkboxes, and bold text are fine. This list gives three tunes:

```text
- Soldier's Joy
2. Red Haired Boy
[ ] Sally Goodin
```

### Keys and tunings

A key or a tuning can come after the title. Write the key as a capital letter. Here, all three tunes are in A, and the last two also have the tuning AEAE:

```text
Old Joe Clark A
Cluck Old Hen (A, AEAE)
Sally Ann - A AEAE
```

A key that is part of the name stays in the title. "Waltz in A" is a tune called Waltz in A.

### Headings

A heading can give a key or a status to the tunes below it. Here, Forked Deer and Angeline the Baker are in D, and you know them. Big Scioty is in G, and its status is **Unknown**, for tunes that you want to learn:

```text
Tunes I know
Key of D
Forked Deer
Angeline the Baker

Want to learn
Key of G
Big Scioty
```

You can also write "D tunes" for a key, and "Known" or "Learning" for a status. If a line is another kind of heading, end it with a colon. Crosstune then leaves it out, and the key and status of the headings before it end there:

```text
Festival 2019:
```

### Two tunes on one line

Put a slash with a space on each side between the titles. This line gives two tunes:

```text
Silver Spear / Mason's Apron
```

### Lists with Markdown

Some notes apps use Markdown, which is plain text with signs such as `#` and `**` for headings and bold text. Crosstune reads it:

- A line that starts with `#` is a heading.
- `[Lost Girl](https://www.youtube.com/watch?v=abc123)` gives the title Lost Girl and its link.
- A table is read as columns, so you [check the columns](/help/import/files#check-the-columns) next. Headings do not change the tunes in a table.

This table gives two tunes with their keys:

```text
| Tune        | Key |
| ----------- | --- |
| Lost Girl   | G   |
| Forked Deer | D   |
```

## Spreadsheet cells

Select the cells in your spreadsheet, copy them, and paste them. Include the row with the column names if there is one. Then [check the columns](/help/import/files#check-the-columns).

## Links to tracks

Paste one link on each line. Crosstune looks up the title of each track, so you need an internet connection. Links from Spotify work here too.

If you write the title on the same line, Crosstune uses your title and adds the link to that tune:

```text
Lost Girl https://www.youtube.com/watch?v=abc123
```

To import a whole playlist, see [Import a playlist](/help/import/playlists).

## Lists that need AI

Crosstune reads most lists on your phone, tablet, or computer. Some text is too untidy for that, such as long sentences or many titles on one line with commas between them.

For such a list, Crosstune asks: "Read this list with AI?" If you choose **Allow and Continue**, it sends the text of your list to Anthropic, an AI company. If you choose **Not Now**, nothing is sent. Crosstune then shows the tunes that it can find on its own, and you can correct them.

Crosstune does not keep the text. Anthropic normally deletes it within 30 days, and does not use it to train AI. The [privacy policy](/privacy#ai-providers) has more about this. If you are under 18, ask a parent or guardian before you allow it.

On the free plan, Crosstune asks each time, because each list that AI reads uses one of your [free AI reads](/help/import/photos#how-many-pages-you-can-read). When you have none left, you can still paste lists, and Crosstune reads them without AI. With Premium, once you allow it, Crosstune does not ask again.

You can [turn AI reading off](/help/import/photos#turn-ai-reading-off) in Settings.
