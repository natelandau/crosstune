import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate'
import { expect, test, vi } from 'vitest'
import { workbookOf } from '../../../test/workbookFile'
import { ImportReadError } from '../importReadError'
import { readWorkbook } from './readWorkbook'

test('a long tab keeps every row when it is unpacked in pieces', () => {
  // Numbers that do not repeat, so the packed tab is far longer than one piece.
  const texts = Array.from({ length: 20_000 }, (_, index) =>
    String((index * 7_919_317) % 99_999_989),
  )
  const rows = texts.map((text) => `<row><c><v>${text}</v></c></row>`).join('')
  expect(readWorkbook(workbookOf({ rows })).tabs[0]?.rows).toEqual(texts.map((text) => [text]))
})

test('tabs that name one part parse it once', () => {
  const parse = vi.spyOn(DOMParser.prototype, 'parseFromString')
  const { tabs } = readWorkbook(
    workbookOf({
      rows: '<row><c><v>7</v></c></row>',
      targets: ['tab.xml', 'TAB.xml', '/xl/Tab.xml'],
    }),
  )
  expect(tabs.map((tab) => tab.rows)).toEqual([[['7']], [['7']], [['7']]])
  const parsedTabs = parse.mock.calls.filter(([xml]) => String(xml).includes('<worksheet>'))
  expect(parsedTabs).toHaveLength(1)
})

test.each([
  ['s', '', ''],
  ['s', ' 0 ', 'Lost Girl'],
  ['n', ' 7 ', '7'],
  ['b', ' 1 ', 'TRUE'],
  ['d', ' 2019-05-01 ', '2019-05-01'],
  ['str', ' Lost Girl ', ' Lost Girl '],
  ['str', 'Lost_x0000_Girl', 'Lost\uFFFDGirl'],
  ['str', 'Lost <!-- <v> --><![CDATA[<!-- Girl]]>', 'Lost <!-- Girl'],
  ['str', 'Lost <!-- a -- b -->Girl', 'Lost Girl'],
  ['str', 'Lost <?a?>Girl', 'Lost Girl'],
  ['str', 'Lost\r\r<?a?>\nGirl', 'Lost\n\n\nGirl'],
  ['str', '<![CDATA[Lost &amp; <b>]]]]><![CDATA[>Girl]]>', 'Lost &amp; <b>]]>Girl'],
])('a cell of the kind %s with the value "%s" holds "%s"', (kind, value, text) => {
  const rows = `<row><c t="${kind}"><v>${value}</v></c><c><v>1</v></c></row>`
  const workbook = workbookOf({ rows, sharedStrings: '<si><t>Lost Girl</t></si>' })
  expect(readWorkbook(workbook).tabs[0]?.rows).toEqual([[text, '1']])
})

test('a cell with as much text as Google Sheets allows opens', () => {
  const text = 'a'.repeat(50_000)
  const rows = `<row><c t="str"><v>${text}</v></c></row>`
  expect(readWorkbook(workbookOf({ rows })).tabs[0]?.rows).toEqual([[text]])
})

const declarations = (count: number, prefix: string) =>
  Array.from({ length: count }, (_, index) => ` xmlns:${prefix}${index}="a"`).join('')
const nested = Array.from({ length: 20 }, (_, depth) => `<e${declarations(100, `n${depth}_`)}>`)

test.each([
  ['shared strings', { rows: '', sharedStrings: '<si/>'.repeat(1_000_001) }],
  ['attributes of one element', { rows: `<e${' a=""'.repeat(300)}/>` }],
  ['namespaces of nested elements', { rows: nested.join('') + '</e>'.repeat(nested.length) }],
  ['characters in a namespace name', { rows: `<e xmlns = "${'a'.repeat(1_000)}"/>` }],
  ['characters in CDATA', { rows: `<e/>${`<![CDATA[${'a'.repeat(5_000_001)}]]>`.repeat(2)}` }],
])('refuses too many %s before parsing them', (_, parts) => {
  const parse = vi.spyOn(DOMParser.prototype, 'parseFromString')
  expect(() => readWorkbook(workbookOf(parts))).toThrow(
    new ImportReadError('workbook', 'too_large'),
  )
  const parsed = parse.mock.calls.map(([xml]) => String(xml))
  expect(parsed.some((xml) => xml.includes('<si/>') || xml.includes('<e'))).toBe(false)
})

test('opens a workbook whose every row declares its namespaces', () => {
  const row = '<row xmlns:a="a" xmlns:b="b"><c><v>7</v></c></row>'
  expect(readWorkbook(workbookOf({ rows: row.repeat(2_000) })).tabs[0]?.rows).toHaveLength(2_000)
})

const longString = `<si><t>${'a'.repeat(50_000)}</t></si>`
// The most rows of 256 cells that stay under the limit, which leaves room for 64 cells.
const wideRows = '<row><c r="IV1"><v>7</v></c></row>'.repeat(3_906)
const cellsInOnePlace = (count: number) => `<row>${'<c r="A1"><v>7</v></c>'.repeat(count)}</row>`
const longCells = (count: number, place: string) =>
  `<row>${`<c r="${place}" t="s"><v>0</v></c>`.repeat(count)}</row>`

test.each([
  ['cells', { rows: wideRows + cellsInOnePlace(65) }],
  ['characters', { rows: longCells(401, 'A1'), sharedStrings: longString }],
])('counts the %s of every cell that names one place', (_, parts) => {
  expect(() => readWorkbook(workbookOf(parts))).toThrow(
    new ImportReadError('workbook', 'too_large'),
  )
})

test.each([
  ['as many cells in one place as the limit allows', wideRows + cellsInOnePlace(64), 3_907],
  ['cells past column IV', longCells(401, 'IW1'), 0],
  ['a namespace name of 60 references', `<row xmlns="${'&amp;'.repeat(60)}"/>`, 0],
  ['as much CDATA as the limit allows', `<![CDATA[${'a'.repeat(10_000_000)}]]>`, 0],
  ['cells with only a style', wideRows + '<row><c r="A1" s="1"/></row>'.repeat(65), 3_906],
])('opens a workbook with %s', (_, rows, count) => {
  const workbook = readWorkbook(workbookOf({ rows, sharedStrings: longString }))
  expect(workbook.tabs[0]?.rows).toHaveLength(count)
})

const svg = `<svg${declarations(5, 'a')}>`

test.each([
  ['escaped', svg.replace('<', '&lt;')],
  ['in CDATA', `<![CDATA[${svg}]]>`],
])('does not count the namespaces in the text of a cell: %s', (_, text) => {
  const sharedStrings = `<si><t>${text}</t></si>`.repeat(400)
  const rows = '<row><c t="s"><v>399</v></c></row>'
  expect(readWorkbook(workbookOf({ rows, sharedStrings })).tabs[0]?.rows).toEqual([[svg]])
})

test('refuses a workbook part with a name that no real file has', () => {
  const folder = 'a/'.repeat(500)
  const parts = Object.entries(unzipSync(workbookOf({ rows: '' }))).map(([name, bytes]) => [
    name.replace('xl/', folder),
    strToU8(strFromU8(bytes).replace('xl/', folder)),
  ])
  expect(() => readWorkbook(zipSync(Object.fromEntries(parts)))).toThrow(
    new ImportReadError('workbook', 'too_large'),
  )
})

test.each([
  ['a comment', '<!<?a?>---->'],
  ['a comment around another comment', '<<!-- -->!---->'],
  ['a comment in three pieces', '<<?a?>!<?a?>---->'],
  ['a comment with a piece in CDATA', '<<![CDATA[!--]]>-->'],
  ['a DOCTYPE', '<!DOC<!-- -->TYPE a>'],
  ['a reference', '&am<?a?>p;'],
])('refuses a workbook in which the halves of %s would join', (_, halves) => {
  const rows = `<row><c t="str"><v>Lost Girl${halves}</v></c></row>`
  expect(() => readWorkbook(workbookOf({ rows }))).toThrow(
    new ImportReadError('workbook', 'not_a_workbook'),
  )
})

test('opens a workbook with a CDATA section in every cell, without parsing one', () => {
  const parse = vi.spyOn(DOMParser.prototype, 'parseFromString')
  const row = '<row><c t="str"><v><![CDATA[Lost Girl]]></v></c></row>'
  const { tabs } = readWorkbook(workbookOf({ rows: row.repeat(100) }))
  expect(tabs[0]?.rows).toEqual(Array.from({ length: 100 }, () => ['Lost Girl']))
  expect(parse.mock.calls.some(([xml]) => String(xml).includes('<![CDATA['))).toBe(false)
})

test('opens a workbook with old line breaks around a comment before its root', () => {
  const parts = unzipSync(workbookOf({ rows: '<row><c><v>7</v></c></row>' }))
  const start = '<?xml version="1.0"?>\r\r<!-- a -->\r'
  parts['xl/tab.xml'] = strToU8(start + strFromU8(parts['xl/tab.xml'] ?? new Uint8Array()))
  expect(readWorkbook(zipSync(parts)).tabs[0]?.rows).toEqual([['7']])
})

test('refuses a zip file with more entries than any workbook has', () => {
  const parts = unzipSync(workbookOf({ rows: '' }))
  for (let index = 0; index < 10_000; index += 1) parts[`xl/${index}`] = new Uint8Array()
  expect(() => readWorkbook(zipSync(parts, { level: 0 }))).toThrow(
    new ImportReadError('workbook', 'too_large'),
  )
})
