import { strToU8, zipSync } from 'fflate'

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

/** The bytes of a small Excel file with the given rows. */
export function workbookOf({
  rows,
  sharedStrings = '',
  targets = ['tab.xml'],
}: Parts): Uint8Array<ArrayBuffer> {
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
