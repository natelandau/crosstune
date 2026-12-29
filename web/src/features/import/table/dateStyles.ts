import { childNamed, childrenNamed } from './workbookXml'

/**
 * The formats for a date that every workbook has without naming them. The ones after 22 are for
 * East Asian languages.
 */
const DATE_FORMATS: readonly string[] = [
  [14, 15, 16, 17, 22],
  [27, 28, 29, 30, 31, 34, 35, 36],
  [50, 51, 52, 53, 54, 57, 58],
]
  .flat()
  .map(String)

/** The parts of a format that show as they are: a text in quotes, a name in brackets, one sign. */
const LITERALS = /"[^"]*(?:"|$)|\[[^\]]*(?:\]|$)|[\\_*][^]?/g
// A month alone has the letter of a minute.
const DAY_OR_YEAR = /[dy]/i

/** Find the numbers of the styles that show a date, as a cell names them, in the styles part. */
export function findDateStyles(root: Element): ReadonlySet<string> {
  const own = childNamed(root, 'numFmts')
  const formats = new Set(DATE_FORMATS)
  for (const format of own ? childrenNamed(own, 'numFmt') : []) {
    const code = format.getAttribute('formatCode') ?? ''
    if (DAY_OR_YEAR.test(code.replace(LITERALS, ''))) {
      formats.add(format.getAttribute('numFmtId') ?? '')
    }
  }
  const styles = childNamed(root, 'cellXfs')
  return new Set(
    (styles ? childrenNamed(styles, 'xf') : []).flatMap((style, index) =>
      formats.has(style.getAttribute('numFmtId') ?? '') ? [String(index)] : [],
    ),
  )
}
