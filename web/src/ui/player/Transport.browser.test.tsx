import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { renderWithProviders } from '../../test/render'
import { NEXT_TUNE, PREVIOUS_TUNE, Transport } from './Transport'

it.each([
  { canGoPrevious: true, canGoNext: true },
  { canGoPrevious: false, canGoNext: true },
  { canGoPrevious: true, canGoNext: false },
])(
  'a tunes transport names Previous Tune and Next Tune and disables an end it cannot reach: $canGoPrevious, $canGoNext',
  async ({ canGoPrevious, canGoNext }) => {
    const onPrevious = vi.fn()
    const onNext = vi.fn()
    renderWithProviders(
      <Transport
        sides="tunes"
        playing={false}
        playLabel="Play"
        disabled={false}
        onTogglePlay={() => {}}
        onPrevious={onPrevious}
        onNext={onNext}
        canGoPrevious={canGoPrevious}
        canGoNext={canGoNext}
      />,
    )
    const previous = page.getByRole('button', { name: PREVIOUS_TUNE })
    const next = page.getByRole('button', { name: NEXT_TUNE })
    await expect.element(previous).toHaveProperty('disabled', !canGoPrevious)
    await expect.element(next).toHaveProperty('disabled', !canGoNext)

    if (canGoPrevious) await previous.click()
    if (canGoNext) await next.click()
    expect(onPrevious).toHaveBeenCalledTimes(canGoPrevious ? 1 : 0)
    expect(onNext).toHaveBeenCalledTimes(canGoNext ? 1 : 0)
  },
)
