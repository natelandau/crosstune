import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { renderWithProviders } from '../test/render'
import { emulateReducedMotion } from '../test/reducedMotion'
import { elementStill, pollStill } from '../test/stillPoll'
import { Button } from './Button'
import { DONE, WORKING } from './WorkingMark'
import { DONE_HOLD_MS, WORKING_DELAY_MS } from './useWorking'
import { Capsule } from './Capsule'
import { removeFilterLabel } from './filterCopy'
import { fire } from '../test/gestures'

/** Work that runs past the working delay. */
const WORK_MS = WORKING_DELAY_MS + 200

it('takes an accessible name that differs from its visible label', async () => {
  renderWithProviders(<Button label="Link" name="Link The Silver Spear" />)
  const button = page.getByRole('button', { name: 'Link The Silver Spear', exact: true })
  await expect.element(button).toBeVisible()
  await expect.element(button).toHaveTextContent('Link')
})

it('shows a focus ring on keyboard focus only', async () => {
  renderWithProviders(<Button label="Save" variant="primary" />)
  const save = () => getComputedStyle(page.getByRole('button', { name: 'Save' }).element())
  await expect.poll(() => save().outlineStyle).not.toBe('solid')
  await userEvent.keyboard('{Tab}')
  await expect.poll(() => save().outlineStyle).toBe('solid')
})

it.each([
  ['touch', 44],
  ['pointer', 24],
] as const)("a token's remove control reaches the %s target in both axes", async (density, min) => {
  renderWithProviders(
    <Capsule label="Reel" set onRemove={() => {}} removeLabel={removeFilterLabel('Reel')} />,
    {
      density,
    },
  )
  const remove = page.getByRole('button', { name: removeFilterLabel('Reel') })
  await expect.element(remove).toBeVisible()
  await expect
    .poll(() => remove.element().getBoundingClientRect().width)
    .toBeGreaterThanOrEqual(min)
  await expect
    .poll(() => parseFloat(getComputedStyle(remove.element(), '::after').height))
    .toBeGreaterThanOrEqual(min)
})

it.each(['compact', 'regular'] as const)(
  'takes a press 44px tall and wide with a %s touch button',
  async (size) => {
    renderWithProviders(
      <div className="p-10">
        <Button label="OK" variant="primary" size={size} />
      </div>,
      { density: 'touch' },
    )
    const button = page.getByRole('button', { name: 'OK' })
    await expect.element(button).toBeVisible()
    const missed = () => {
      const { left, top, width, height } = button.element().getBoundingClientRect()
      const reach = { above: [0, -21], below: [0, 21], left: [-21, 0], right: [21, 0] }
      return Object.entries(reach)
        .filter(([, [dx, dy]]) => {
          const hit = document.elementFromPoint(left + width / 2 + dx!, top + height / 2 + dy!)
          return !button.element().contains(hit)
        })
        .map(([side]) => side)
    }
    await expect.poll(missed).toEqual([])
  },
)

it('keeps one status region through the work, empty while idle', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    renderWithProviders(<Button label="Save" variant="primary" onPress={settleAfter(WORK_MS)} />)
    await expect.element(page.getByRole('button', { name: 'Save' })).toBeVisible()
    const region = page.getByRole('button', { name: 'Save' }).element().nextElementSibling!
    expect(region.getAttribute('aria-live')).toBe('polite')
    expect(region.textContent).toBe('')
    press('Save')
    await vi.advanceTimersByTimeAsync(WORKING_DELAY_MS)
    await pollStill(() => region.textContent).toBe(WORKING)
    await vi.advanceTimersByTimeAsync(WORK_MS - WORKING_DELAY_MS)
    await pollStill(() => region.textContent).toBe(DONE)
    await vi.advanceTimersByTimeAsync(DONE_HOLD_MS)
    await pollStill(() => region.textContent).toBe('')
    expect(page.getByRole('button', { name: 'Save' }).element().nextElementSibling).toBe(region)
  } finally {
    vi.useRealTimers()
  }
})

/** The live region beside a button that says its work is running or done. */
const announced = (name: string) =>
  page.getByRole('button', { name }).element().nextElementSibling?.textContent ?? null

/** Presses without a browser action, which would move a fake clock. */
function press(name: string) {
  ;(page.getByRole('button', { name }).element() as HTMLElement).click()
}

function settleAfter<T>(ms: number, value?: T, fail = false): () => Promise<T | undefined> {
  return () =>
    new Promise((resolve, reject) => {
      setTimeout(() => (fail ? reject(new Error('Offline')) : resolve(value)), ms)
    })
}

it('shows a spinner once work runs past the working delay, then a check, then the label', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    renderWithProviders(
      <Button label="Save" variant="primary" onPress={settleAfter(WORKING_DELAY_MS + 1100)} />,
    )
    const button = page.getByRole('button', { name: 'Save' })
    const label = button.getByText('Save')
    await expect.element(label).toBeVisible()
    press('Save')
    await vi.advanceTimersByTimeAsync(WORKING_DELAY_MS - 1)
    await pollStill(() => announced('Save')).toBe('')
    await pollStill(() => getComputedStyle(label.element()).opacity).toBe('1')
    await vi.advanceTimersByTimeAsync(1)
    await pollStill(() => announced('Save')).toBe(WORKING)
    await vi.advanceTimersByTimeAsync(1100)
    await pollStill(() => announced('Save')).toBe(DONE)
    await vi.advanceTimersByTimeAsync(DONE_HOLD_MS)
    await pollStill(() => announced('Save')).toBe('')
    await pollStill(() => getComputedStyle(label.element()).opacity).toBe('1')
  } finally {
    vi.useRealTimers()
  }
})

it('returns the label on failure', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    const onFailed = vi.fn()
    renderWithProviders(
      <Button
        label="Save"
        variant="primary"
        onPress={settleAfter(500, undefined, true)}
        onFailed={onFailed}
      />,
    )
    const button = page.getByRole('button', { name: 'Save' })
    await expect.element(button).toBeVisible()
    press('Save')
    await vi.advanceTimersByTimeAsync(500)
    await pollStill(() => onFailed).toHaveBeenCalledTimes(1)
    expect(onFailed.mock.calls[0]![0]).toBeInstanceOf(Error)
    await pollStill(() => announced('Save')).toBe('')
    await vi.advanceTimersByTimeAsync(2000)
    expect(announced('Save')).toBe('')
    await pollStill(() => getComputedStyle(button.getByText('Save').element()).opacity).toBe('1')
  } finally {
    vi.useRealTimers()
  }
})

it('does not press when blocked', async () => {
  const onPress = vi.fn()
  renderWithProviders(<Button label="Save" variant="primary" isBlocked onPress={onPress} />)
  await expect.element(page.getByRole('button', { name: 'Save' })).toBeVisible()
  press('Save')
  expect(onPress).not.toHaveBeenCalled()
})

function holdDown(element: Element) {
  fire(element, 'pointerdown')
  onTestFinished(() => fire(element, 'pointerup'))
}

it('keeps its scale while pressed under reduced motion', async () => {
  await emulateReducedMotion()
  renderWithProviders(<Button label="Save" variant="text" />)
  const button = page.getByRole('button', { name: 'Save' })
  await expect.element(button).toBeVisible()
  holdDown(button.element())
  await expect.element(button).toHaveAttribute('data-pressed', 'true')
  await expect.poll(() => button.element().getAnimations()).toHaveLength(0)
  expect(getComputedStyle(button.element()).scale).toMatch(/^(none|1)$/)
})

it('ignores presses while aria-disabled and keeps its focus', async () => {
  const onPress = vi.fn()
  renderWithProviders(<Button label="Reset" aria-disabled onPress={onPress} />)
  const button = page.getByRole('button', { name: 'Reset' })
  await expect.element(button).toHaveAttribute('aria-disabled', 'true')
  ;(button.element() as HTMLElement).focus()
  ;(button.element() as HTMLElement).click()
  await userEvent.keyboard('{Enter}')
  await expect.element(button).toHaveFocus()
  expect(onPress).not.toHaveBeenCalled()
  await expect.element(button).not.toHaveAttribute('aria-busy')
})

it('marks itself busy while its work runs past the delay', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    renderWithProviders(<Button label="Save" variant="primary" onPress={settleAfter(WORK_MS)} />)
    const button = page.getByRole('button', { name: 'Save' })
    await elementStill(button).toBeVisible()
    press('Save')
    await vi.advanceTimersByTimeAsync(WORKING_DELAY_MS)
    await elementStill(button).toHaveAttribute('aria-busy', 'true')
    await vi.advanceTimersByTimeAsync(1400)
    await elementStill(button).not.toHaveAttribute('aria-busy')
  } finally {
    vi.useRealTimers()
  }
})
