import { describe, expect, test } from 'vitest'
import cases from '../../../../fixtures/import/list.json'
import { readList } from './readList'

describe('readList', () => {
  // The Swift client reads the same file, so both clients read every list the same way.
  test.each(cases)('$name', (c) => {
    const read = readList(c.input)
    expect({
      tunes: read.tunes.map((tune) => ({
        title: tune.title,
        key: tune.key,
        modes: tune.modes,
        tuning: tune.looseTuning,
        status: tune.status,
        links: tune.links.map((link) => link.url),
      })),
      lineCount: read.lineCount,
    }).toEqual(c.expected)
  })

  test('every tune of a line carries the line as it was written', () => {
    const { tunes } = readList('  - Silver Spear D / [Drowsy Maggie](https://example.com/1) \n')
    const source = '- Silver Spear D / [Drowsy Maggie](https://example.com/1)'
    expect(tunes.map((tune) => tune.source)).toEqual([source, source])
  })

  // Ignoring case in Unicode would make each of these letters equal an ASCII one.
  test.each([
    ['a status heading', 'Learn\u0131ng'],
    ['a key heading', '\u212aey of G'],
    ['a key heading that ends in "tunes"', 'G tune\u017f'],
    ['a mode', 'Lost Girl A m\u0130nor'],
    ['a sign', 'Lost Girl A \u017fharp'],
    ['a tuning name', 'Lost Girl (Cro\u017f\u017f A)'],
  ])('a letter outside ASCII never spells %s', (_, line) => {
    expect(readList(line).tunes).toMatchObject([{ title: line, key: null, looseTuning: null }])
  })

  test('a letter outside ASCII never spells a link label', () => {
    const { tunes } = readList('Lost Girl [lin\u212a](https://example.com/1)')
    expect(tunes.map((tune) => tune.title)).toEqual(['Lost Girl lin\u212a'])
  })

  test.each([
    ['a number', '[1. ▶](https://example.com/1)', ''],
    ['a checkbox', '[[x] ▶](https://example.com/1)', ''],
    ['a bullet', '[- ▶](https://example.com/1)', ''],
    ['a number, after a title', 'Lost Girl [1. ▶](https://example.com/1)', 'Lost Girl 1. ▶'],
  ])('a link whose text is only an icon after %s is kept', (_, line, title) => {
    const { tunes } = readList(line)
    expect(tunes).toMatchObject([{ title, links: [{ url: 'https://example.com/1' }] }])
  })
})
