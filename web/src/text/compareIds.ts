/** Order two ids by code unit: a stable tie-break that never depends on the locale. */
export function compareIds(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}
