import { expect, it } from 'vitest'
import { readMarkdownTable } from './markdownTable'

// The comment ends with its list, so the tag starts HTML that takes in the fence.
it('finds a table after a list that holds an open comment', async () => {
  const text = '- <!-- a\n<b>\n~~~ a b\n\n|Tune|Key|\n|--|--|\n|Lost Girl|G|'
  expect((await readMarkdownTable(text))?.rows).toEqual([
    ['Tune', 'Key'],
    ['Lost Girl', 'G'],
  ])
})
