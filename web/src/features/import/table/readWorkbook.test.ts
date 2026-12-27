import { strToU8, zipSync } from 'fflate'
import { expect, test, vi } from 'vitest'
import { readWorkbook } from './readWorkbook'

const RELATIONSHIPS = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'

interface Parts {
  /** The XML of the one part that every tab names. */
  rows: string
  sharedStrings?: string
  /** The target of each tab. */
  targets?: string[]
}

function relationship(id: string, type: string, target: string): string {
  return `<Relationship Id="${id}" Type="${RELATIONSHIPS}/${type}" Target="${target}"/>`
}

function workbookOf({ rows, sharedStrings = '', targets = ['tab.xml'] }: Parts): Uint8Array {
  const sheets = targets.map((_, index) => `<sheet name="Tab ${index}" r:id="tab${index}"/>`)
  const relationships = targets.map((target, index) =>
    relationship(`tab${index}`, 'worksheet', target),
  )
  relationships.push(relationship('strings', 'sharedStrings', 'strings.xml'))
  const parts = {
    '_rels/.rels': `<Relationships>${relationship('a', 'officeDocument', 'xl/book.xml')}</Relationships>`,
    'xl/book.xml': `<workbook xmlns:r="${RELATIONSHIPS}"><sheets>${sheets.join('')}</sheets></workbook>`,
    'xl/_rels/book.xml.rels': `<Relationships>${relationships.join('')}</Relationships>`,
    'xl/strings.xml': `<sst>${sharedStrings}</sst>`,
    'xl/tab.xml': `<worksheet><sheetData>${rows}</sheetData></worksheet>`,
  }
  return zipSync(
    Object.fromEntries(Object.entries(parts).map(([name, xml]) => [name, strToU8(xml)])),
  )
}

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
