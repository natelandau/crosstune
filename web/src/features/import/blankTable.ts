/**
 * Whether no cell of a table holds a letter or a number. A CSV of empty cells, such as `,,`, is
 * read as cells of commas.
 */
export function isBlankTable(rows: readonly string[][]): boolean {
  return !rows.some((row) => row.some((cell) => /[\p{L}\p{N}]/u.test(cell)))
}
