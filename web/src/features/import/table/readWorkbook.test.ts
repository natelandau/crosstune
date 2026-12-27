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
