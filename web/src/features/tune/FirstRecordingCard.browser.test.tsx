import { page } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { FirstRecordingCard } from './FirstRecordingCard'
import { LINK_RECORDING_ITEM } from './linkRecordingCopy'
import { FIRST_RECORDING_HINT, SEARCH_ONLINE, PASTE_LINK, RECORD } from './tuneMediaCopy'

function mount(recordAvailable: boolean) {
  const handlers = { onRecord: vi.fn(), onLinkRecording: vi.fn(), onPaste: vi.fn(), find: vi.fn() }
  renderWithProviders(
    <FirstRecordingCard
      recordAvailable={recordAvailable}
      find={{ label: SEARCH_ONLINE, onPress: handlers.find }}
      onRecord={handlers.onRecord}
      onLinkRecording={handlers.onLinkRecording}
      onPaste={handlers.onPaste}
    />,
  )
  return handlers
}

const button = (name: string) => page.getByRole('button', { name, exact: true })

it('offers Record, Link Recording…, Paste Link, and Search Online where recording is available', async () => {
  const handlers = mount(true)
  await button(RECORD).click()
  await button(LINK_RECORDING_ITEM).click()
  await button(PASTE_LINK).click()
  await button(SEARCH_ONLINE).click()
  await expect.poll(() => handlers.onRecord).toHaveBeenCalledOnce()
  await expect.poll(() => handlers.onLinkRecording).toHaveBeenCalledOnce()
  await expect.poll(() => handlers.onPaste).toHaveBeenCalledOnce()
  await expect.poll(() => handlers.find).toHaveBeenCalledOnce()
})

it('leaves Record out where recording is unavailable', async () => {
  mount(false)
  await expect.element(button(PASTE_LINK)).toBeVisible()
  await expect.element(button(SEARCH_ONLINE)).toBeVisible()
  expect(button(RECORD).query()).toBeNull()
})

it('shows the refusal only after a tap, and not again on a later offline spell', async () => {
  const REASON = 'Needs a connection'
  const card = (refused?: string) => (
    <FirstRecordingCard
      recordAvailable
      find={{ label: SEARCH_ONLINE, onPress: vi.fn(), refused }}
      onRecord={vi.fn()}
      onLinkRecording={vi.fn()}
      onPaste={vi.fn()}
    />
  )
  const { rerender } = renderWithProviders(card(REASON))
  expect(page.getByText(REASON).query()).toBeNull()
  await button(SEARCH_ONLINE).click()
  await expect.element(page.getByText(REASON)).toBeVisible()
  rerender(card(undefined))
  await expect.element(page.getByText(REASON)).not.toBeInTheDocument()
  rerender(card(REASON))
  await expect.element(button(SEARCH_ONLINE)).toBeVisible()
  expect(page.getByText(REASON).query()).toBeNull()
})

/** How many lines a button's label takes. */
function labelLines(button: HTMLElement, label: string): number {
  const walker = document.createTreeWalker(button, NodeFilter.SHOW_TEXT)
  let text = walker.nextNode()
  while (text && text.textContent !== label) text = walker.nextNode()
  if (!text) throw new Error(`labelLines: expected the text "${label}" in the button, found none`)
  const range = document.createRange()
  range.selectNodeContents(text)
  return new Set([...range.getClientRects()].map((rect) => Math.round(rect.top))).size
}

it.each([
  ['two columns at a phone width', 380, '100%', true, 2, 'pointer'],
  ['two columns on touch at a phone width', 380, '100%', true, 2, 'touch'],
  ['one column once the text is larger', 380, '125%', true, 1, 'pointer'],
  // A phone's card at the default and the largest text size setting.
  ['two columns on a phone at the default text size', 354, '100%', true, 2, 'touch'],
  ['one column on a phone at the largest text size', 357, '106.25%', true, 1, 'touch'],
  ['one column in a narrow window', 260, '100%', true, 1, 'pointer'],
  ['one column with no gap where Record would be', 260, '100%', false, 1, 'pointer'],
] as const)(
  'lays its buttons out in %s, never wrapping a label',
  async (_, width, rootSize, record, columns, density) => {
    const root = document.documentElement
    root.style.fontSize = rootSize
    onTestFinished(() => void root.style.removeProperty('font-size'))
    renderWithProviders(
      <div style={{ width }}>
        <FirstRecordingCard
          recordAvailable={record}
          find={{ label: SEARCH_ONLINE, onPress: vi.fn() }}
          onRecord={vi.fn()}
          onLinkRecording={vi.fn()}
          onPaste={vi.fn()}
        />
      </div>,
      { density },
    )
    const names = record
      ? [RECORD, LINK_RECORDING_ITEM, PASTE_LINK, SEARCH_ONLINE]
      : [LINK_RECORDING_ITEM, PASTE_LINK, SEARCH_ONLINE]
    await expect.element(button(SEARCH_ONLINE)).toBeVisible()
    const boxes = names.map((name) => button(name).element() as HTMLElement)
    names.forEach((name, at) => expect(labelLines(boxes[at]!, name)).toBe(1))
    const rects = boxes.map((box) => box.getBoundingClientRect())
    expect(new Set(rects.map((rect) => Math.round(rect.left))).size).toBe(columns)
    // The first button sits right under the hint, with no empty cell above it.
    const hint = page.getByText(FIRST_RECORDING_HINT).element()
    const cardGap = parseFloat(getComputedStyle(hint.parentElement!).rowGap)
    expect(Math.round(rects[0]!.top - hint.getBoundingClientRect().bottom)).toBe(
      Math.round(cardGap),
    )
    if (columns === 1) {
      // Stacked with one even gap between each pair, so no empty cell leaves a blank row.
      const gaps = rects.slice(1).map((rect, at) => Math.round(rect.top - rects[at]!.bottom))
      expect(new Set(gaps).size).toBe(1)
      expect(gaps[0]).toBeLessThan(rects[0]!.height)
    }
  },
)
