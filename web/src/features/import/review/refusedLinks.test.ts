import { expect, test } from 'vitest'
import { LINK_LIMITS } from '../../../api/vocabulary'
import { foundTune } from '../foundTune'
import { notImportedValue } from '../importCopy'
import { targetLabel } from '../table/targets'
import { withoutRefusedLinks } from './refusedLinks'

const START = 'https://example.com/?q='
const longest = START.padEnd(LINK_LIMITS.url, 'a')

test.each([
  ['at the limit', longest, false],
  ['over the limit', `${longest}a`, true],
  ['over the limit once it is escaped', START.padEnd(LINK_LIMITS.url / 2, '東'), true],
])('keeps only a link that the API takes: %s', (_, url, isRefused) => {
  const kept = { url: 'https://example.com/tune', title: null }
  const link = { url, title: null }
  const tune = foundTune('Lost Girl', { links: [link, kept], notImported: ['Key H'] })
  expect(withoutRefusedLinks(tune)).toMatchObject(
    isRefused
      ? { links: [kept], notImported: ['Key H', notImportedValue(targetLabel('links'), url)] }
      : { links: [link, kept], notImported: ['Key H'] },
  )
})
