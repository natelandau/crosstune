import { expect, it } from 'vitest'
import { readMarkdownTable } from './markdownTable'

it.each([
  // The comment ends with its list, so the tag starts HTML that takes in the fence.
  ['a list that holds an open comment', '- <!-- a\n<b>\n~~~ a b'],
  ['a comment that closes before a line of dashes', '<!-- my notes\n--> ----------'],
  ['a long nested list', `${'- - - - a\n'.repeat(20_000)}\n<!-- a -->`],
])('finds a table after %s', async (_, before) => {
  const text = `${before}\n\n|Tune|Key|\n|--|--|\n|Lost Girl|G|`
  expect((await readMarkdownTable(text))?.rows).toEqual([
    ['Tune', 'Key'],
    ['Lost Girl', 'G'],
  ])
})
