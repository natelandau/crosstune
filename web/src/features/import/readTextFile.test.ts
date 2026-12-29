import { describe, expect, test } from 'vitest'
import cases from '../../../../fixtures/import/text-files.json'
import { readTextFile, textSourceOf } from './readTextFile'

function fileOf(bytes: Uint8Array<ArrayBuffer>): File {
  return new File([bytes], 'tunes.txt', { type: 'text/plain' })
}

describe('readTextFile', () => {
  // The Swift client reads the same file, so both clients decode every file the same way.
  test.each(cases)('$name', async ({ bytes, text }) => {
    const decoded = Uint8Array.from(atob(bytes), (character) => character.charCodeAt(0))
    expect(await readTextFile(fileOf(decoded))).toBe(text)
  })

  test('ends an odd-length UTF-16 file with a replacement character', async () => {
    const bytes = new Uint8Array([0xff, 0xfe, 0x41, 0x00, 0x42])
    expect(await readTextFile(fileOf(bytes))).toBe('A\uFFFD')
  })

  test('replaces a null character of a UTF-16 file', async () => {
    const bytes = new Uint8Array([0xff, 0xfe, 0x41, 0, 0, 0, 0x42, 0])
    expect(await readTextFile(fileOf(bytes))).toBe('A\uFFFDB')
  })

  test('reads a file with only a byte-order mark as no text', async () => {
    for (const bytes of [
      [0xef, 0xbb, 0xbf],
      [0xff, 0xfe],
      [0xfe, 0xff],
    ]) {
      expect(await readTextFile(fileOf(new Uint8Array(bytes)))).toBe('')
    }
  })
})

test.each([
  ['tunes.csv', 'file'],
  ['My Tunes.TSV', 'file'],
  ['tunes.csv.txt', 'paste'],
  ['tunes.xlsx', null],
  ['csv', null],
])('textSourceOf reads %s as %s', (fileName, source) => {
  expect(textSourceOf(fileName)).toBe(source)
})
