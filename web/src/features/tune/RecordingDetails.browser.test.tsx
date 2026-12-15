import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { RecordingDetails } from './MediaRow'

const DATE = 'Dec 6, 2026'
const PARTS = ['0:30', 'Over the free limit', DATE]

/** How many lines a text's box spans. */
function lineCount(element: HTMLElement): number {
  const range = document.createRange()
  range.selectNodeContents(element)
  return new Set([...range.getClientRects()].map((rect) => Math.round(rect.top))).size
}

it.each([
  ['stays on one line where it fits', 400, false],
  ['wraps between its parts, never cutting the date, where it does not fit', 150, true],
] as const)('a recording details line %s', async (_, width, wraps) => {
  renderWithProviders(
    <div style={{ width }}>
      <RecordingDetails parts={PARTS} />
    </div>,
  )
  const date = page.getByText(DATE, { exact: true })
  await expect.element(date).toBeVisible()
  const line = date.element().parentElement!
  expect(line.scrollWidth).toBeLessThanOrEqual(line.clientWidth)
  expect(lineCount(date.element() as HTMLElement)).toBe(1)
  expect(lineCount(line) > 1).toBe(wraps)
})
