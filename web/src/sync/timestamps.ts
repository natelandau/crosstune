/** Order two ISO 8601 timestamps by instant, whatever their spelling of fractional seconds. */
export function compareTimestamps(a: string, b: string): number {
  return Date.parse(a) - Date.parse(b)
}
