import { strToU8, zipSync } from 'fflate'
import { expect, test } from 'vitest'
import { readWorkbook } from './readWorkbook'

const RELATIONSHIPS = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'

function relationship(id: string, type: string, target: string): string {
  return `<Relationship Id="${id}" Type="${RELATIONSHIPS}/${type}" Target="${target}"/>`
}

function workbookWithRows(rows: string): Uint8Array {
  const parts = {
    '_rels/.rels': `<Relationships>${relationship('a', 'officeDocument', 'xl/book.xml')}</Relationships>`,
    'xl/book.xml': `<workbook xmlns:r="${RELATIONSHIPS}"><sheets><sheet name="Tunes" r:id="b"/></sheets></workbook>`,
    'xl/_rels/book.xml.rels': `<Relationships>${relationship('b', 'worksheet', 'tab.xml')}</Relationships>`,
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
  expect(readWorkbook(workbookWithRows(rows)).tabs[0]?.rows).toEqual(texts.map((text) => [text]))
})
