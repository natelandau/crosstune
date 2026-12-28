import { expect, it, vi } from 'vitest'
import { workbookOf } from '../../test/workbookFile'
import { csvDocument } from '../settings/export/csv'
import {
  FILE_NOT_READABLE,
  NO_TUNES_IN_FILE,
  ONE_FILE_ONLY,
  TEXT_FILE_TOO_LARGE,
  WORKBOOK_TOO_LARGE,
  fileTooLarge,
  unknownFileKind,
} from './importCopy'
import { MAX_FILE_BYTES, openImportFile, refusalOf } from './openImportFile'
import { ImportReadError } from './importReadError'
import * as reading from './table/openWorkbook'

const file = (name: string, { type = '', bytes = 1 } = {}) =>
  new File([new Uint8Array(bytes)], name, { type })
const csv = file('tunes.csv')
const photo = file('list.jpg', { type: 'image/jpeg' })

it.each([
  ['a spreadsheet', [csv], null],
  ['several photos', [photo, file('IMG_1.HEIC')], null],
  ['a large photo', [file('a.png', { type: 'image/png', bytes: MAX_FILE_BYTES + 1 })], null],
  ['a file of the maximum size', [file('a.csv', { bytes: MAX_FILE_BYTES })], null],
  [
    'a file over the maximum size',
    [file('a.txt', { bytes: MAX_FILE_BYTES + 1 })],
    fileTooLarge(MAX_FILE_BYTES),
  ],
  ['several spreadsheets', [csv, file('b.xlsx')], ONE_FILE_ONLY],
  ['a photo with a spreadsheet', [photo, csv], ONE_FILE_ONLY],
  ['an unknown kind', [csv, file('Tunes.v2.PDF')], unknownFileKind('pdf')],
  ['an image that is not a photo', [file('a.gif', { type: 'image/gif' })], unknownFileKind('gif')],
  ['a name with no extension', [file('My tunes')], unknownFileKind(null)],
  ['a name that starts with a dot', [file('.profile')], unknownFileKind(null)],
])('says why it refuses %s, if it does', (_, files, refusal) => {
  expect(refusalOf(files)).toBe(refusal)
})

it.each([
  ['a CSV of blank lines', new File(['\n  \n\n'], 'a.csv')],
  ['a CSV of empty cells', new File([',,\n,,\n'], 'a.csv')],
  [
    'a workbook of empty tabs',
    new File([workbookOf({ rows: '', targets: ['tab.xml', 'tab.xml'] })], 'a.xlsx'),
  ],
  ['a text file with no text', new File([' \n'], 'a.txt')],
])('finds no tunes in %s', async (_, empty) => {
  await expect(openImportFile(empty)).rejects.toThrow(NO_TUNES_IN_FILE)
})

it('reads back every cell of an export with long notes and lyrics', async () => {
  const lines = (text: string) => Array.from({ length: 30 }, () => text).join('\n')
  const rows = [
    ['title', 'notes', 'lyrics', 'added_on'],
    ['Lost Girl', lines('Slow; "steady",\tthen; fast'), lines('Oh;\tmy;\tgirl'), '2026-03-14'],
    ['Cluck Old Hen', '', lines('My old hen; she\tcackles;'), '2026-03-15'],
  ]
  const exported = new File([csvDocument(rows)], 'tunes.csv')
  expect(await openImportFile(exported)).toMatchObject({ kind: 'table', table: { rows } })
})

it('says that a file cannot be opened when the browser cannot read it', async () => {
  const moved = file('tunes.csv')
  vi.spyOn(moved, 'arrayBuffer').mockRejectedValue(new DOMException('gone', 'NotFoundError'))
  await expect(openImportFile(moved)).rejects.toThrow(FILE_NOT_READABLE)
})

it('unpacks no workbook that the person left while the reader loaded', async () => {
  const stop = new AbortController()
  const opened = reading.openWorkbook(workbookOf({ rows: '' }), stop.signal)
  stop.abort()
  await expect(opened).rejects.toMatchObject({ name: 'AbortError' })
})

it('suggests a CSV file for a small workbook that holds too much', async () => {
  vi.spyOn(reading, 'openWorkbook').mockRejectedValue(new ImportReadError('workbook', 'too_large'))
  await expect(openImportFile(file('tunes.xlsx'))).rejects.toThrow(WORKBOOK_TOO_LARGE)
})

it.each(['tunes.csv', 'tunes.txt'])('says that a text file holds too much: %s', async (name) => {
  const tooLong = new File(['a'.repeat(50_001)], name)
  await expect(openImportFile(tooLong)).rejects.toThrow(TEXT_FILE_TOO_LARGE)
})
