/** Order two ISO 8601 timestamps by instant, whatever their spelling of fractional seconds. */
export function compareTimestamps(a: string, b: string): number {
  return Date.parse(a) - Date.parse(b)
}

/** Order two rows oldest first, with the id breaking ties so every device agrees. */
export function compareCreation(
  a: { id: string; created_at: string },
  b: { id: string; created_at: string },
): number {
  return compareTimestamps(a.created_at, b.created_at) || (a.id < b.id ? -1 : 1)
}
