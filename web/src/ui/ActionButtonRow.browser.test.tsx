import { Gauge, Play, SquarePen, TextQuote } from 'lucide-react'
import { afterEach, expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { renderWithProviders } from '../test/render'
import { Button } from './Button'
import { ActionButtonRow } from './ActionButtonRow'

afterEach(async () => {
  delete document.documentElement.dataset.textSize
  await page.viewport(390, 844)
})

/** How far each button's icon and label sit inside its edges, the smaller side. */
const insets = () =>
  [...document.querySelectorAll<HTMLElement>('[data-fit] button')].map((button) => {
    const outer = button.getBoundingClientRect()
    const range = document.createRange()
    range.selectNodeContents(button)
    const inner = range.getBoundingClientRect()
    return Math.min(inner.left - outer.left, outer.right - inner.right)
  })

/** The tune page's row: Play, Practice, and Lyrics, then Edit when `edit` is set, as on touch. */
const row = (edit = false) => (
  <div className="px-4">
    <ActionButtonRow tight>
      <Button variant="primary" icon={Play} solidIcon label="Play" fullWidth />
      <Button variant="secondary" icon={Gauge} label="Practice" fullWidth />
      <Button variant="secondary" icon={TextQuote} label="Lyrics" fullWidth />
      {edit && <Button variant="secondary" icon={SquarePen} label="Edit" fullWidth />}
    </ActionButtonRow>
  </div>
)

it('keeps every label inside its button once the page fonts load', async () => {
  await page.viewport(320, 640)
  // A fixed height keeps the stale fit from resizing the row, which would refit it on its own.
  renderWithProviders(<div className="[&_[data-fit]]:h-12">{row(true)}</div>, { density: 'touch' })
  const element = document.querySelector<HTMLElement>('[data-fit]')!
  // An observer starts with a first notification; wait for the row's own so it cannot refit later.
  await new Promise<void>((resolve) => {
    const observer = new ResizeObserver(() => {
      observer.disconnect()
      resolve()
    })
    observer.observe(element)
  })
  // The row refits by itself once the fonts it asked for are ready.
  await document.fonts.ready
  await expect.poll(() => Math.min(...insets())).toBeGreaterThan(0)
  // The fit measured before the fonts load, whose narrower text left room for more.
  element.dataset.fit = 'full'
  expect(Math.min(...insets())).toBeLessThanOrEqual(0)
  document.fonts.dispatchEvent(new Event('loadingdone'))
  await expect.poll(() => Math.min(...insets())).toBeGreaterThan(0)
})

it.each([
  ['three labels on a narrow phone', undefined, false],
  ['three labels on a narrow phone at the largest text size', 'large', false],
  ['four labels on a narrow phone', undefined, true],
  ['four labels on a narrow phone at the largest text size', 'large', true],
] as const)('fits every label inside its button: %s', async (_, textSize, edit) => {
  if (textSize) document.documentElement.dataset.textSize = textSize
  await page.viewport(320, 640)
  renderWithProviders(row(edit), { density: 'touch' })
  await expect.poll(() => Math.min(...insets())).toBeGreaterThan(0)
})

it.each([undefined, 'large'] as const)(
  'fits hero buttons in a narrow pointer window at text size %s',
  async (textSize) => {
    if (textSize) document.documentElement.dataset.textSize = textSize
    await page.viewport(320, 640)
    renderWithProviders(
      <div className="px-4">
        <ActionButtonRow>
          <Button variant="primary" size="hero" icon={Play} label="Play" />
          <Button variant="secondary" size="hero" icon={Gauge} label="Practice" />
        </ActionButtonRow>
      </div>,
      { density: 'pointer' },
    )
    await expect.element(page.getByRole('button', { name: 'Practice' })).toBeVisible()
    await expect.poll(() => Math.min(...insets())).toBeGreaterThan(0)
    const root = document.documentElement
    await expect.poll(() => root.scrollWidth <= root.clientWidth).toBe(true)
  },
)
