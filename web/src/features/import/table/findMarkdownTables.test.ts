import { expect, it } from 'vitest'
import { readMarkdownTable } from './markdownTable'

it.each([
  // The comment ends with its list, so the tag starts HTML that takes in the fence.
  ['a list that holds an open comment', '- <!-- a\n<b>\n~~~ a b'],
  ['a quoted list that holds a long comment', `> - <!-- ${'a'.repeat(1_500)}\n<b>\n~~~ a b`],
  ['a comment that closes before a line of dashes', '<!-- my notes\n--> ----------'],
  // The tag starts HTML that takes in the fence.
  ['a tag of more than a thousand characters', `<a href="${'a'.repeat(2_000)}">\n~~~ a b`],
  ['a long nested list', `${'- - - - a\n'.repeat(20_000)}\n<!-- a -->`],
])('finds a table after %s', async (_, before) => {
  const text = `${before}\n\n|Tune|Key|\n|--|--|\n|Lost Girl|G|`
  expect((await readMarkdownTable(text))?.rows).toEqual([
    ['Tune', 'Key'],
    ['Lost Girl', 'G'],
  ])
})
