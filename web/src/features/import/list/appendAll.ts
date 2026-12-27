/** Add the values in place. A spread into `push` fails on a very long line. */
export function appendAll<T>(target: T[], added: readonly T[]): T[] {
  for (const value of added) target.push(value)
  return target
}
