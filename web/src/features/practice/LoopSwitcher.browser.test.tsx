import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalRecordingLoop } from '../../db/types'
import { openTestDb } from '../../test/db'
import { renderInPractice } from '../../test/renderInPractice'
import { loopRow } from '../../test/rows'
import { loopName } from '../../domain/loopModel'
import { LoopSwitcher } from './LoopSwitcher'
import { LOOP_SELECTED, NEXT_LOOP, NO_LOOP, PREVIOUS_LOOP } from './practiceCopy'
import type { LoopPlayback } from './useLoopPlayback'

let db: CrosstuneDb
beforeEach(() => {
  db = openTestDb()
})

function row(id: string, start_ms: number, end_ms: number, label: string | null = null) {
  return loopRow({ id, start_ms, end_ms, label })
}

function setup({
  loops = [],
  selectedId = null,
  disabled = false,
}: {
  loops?: LocalRecordingLoop[]
  selectedId?: string | null
  disabled?: boolean
} = {}) {
  const playback: LoopPlayback = { selectedId, select: vi.fn(), hold: vi.fn() }
  const handlers = { onCommand: vi.fn(), onReveal: vi.fn(), announce: vi.fn() }
  renderInPractice(
    <LoopSwitcher
      loops={loops}
      playback={playback}
      nameOf={(row) => loopName(row.label ?? null, row.start_ms, 0)}
      disabled={disabled}
      {...handlers}
    />,
    { db },
  )
  return { playback, ...handlers }
}

const button = (name: string) => page.getByRole('button', { name, exact: true })

describe('LoopSwitcher', () => {
  it('shows the selected loop’s name as plain text', async () => {
    setup({ loops: [row('a', 1000, 5000, 'B part')], selectedId: 'a' })
    await expect.element(page.getByText('B part', { exact: true })).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'B part' })).not.toBeInTheDocument()
  })

  it('names an unnamed loop by its time', async () => {
    setup({ loops: [row('a', 84_000, 90_000)], selectedId: 'a' })
    await expect.element(page.getByText('Loop 1:24', { exact: true })).toBeVisible()
  })

  it('reads No loop with loops but none selected', async () => {
    setup({ loops: [row('a', 20_000, 25_000)] })
    await expect.element(page.getByText(NO_LOOP, { exact: true })).toBeVisible()
  })

  it('is hidden with no loops but keeps its room', async () => {
    setup()
    const switcher = () => document.querySelector<HTMLElement>('[data-loop-switcher]')!
    await expect.poll(() => getComputedStyle(switcher()).visibility).toBe('hidden')
    await expect.poll(() => switcher().inert).toBe(true)
    await expect.poll(() => switcher().getBoundingClientRect().height).toBeGreaterThan(0)
    await expect.element(page.getByRole('button', { name: NEXT_LOOP })).not.toBeInTheDocument()
  })

  it('Next selects the next loop, settles first, reveals it, and announces it', async () => {
    const t = setup({
      loops: [row('a', 1000, 5000, 'A part'), row('b', 20_000, 25_000, 'B part')],
      selectedId: 'a',
    })
    await button(NEXT_LOOP).click()
    await expect.poll(() => t.onCommand).toHaveBeenCalledOnce()
    await expect.poll(() => t.playback.select).toHaveBeenCalledWith('b')
    await expect.poll(() => t.onReveal).toHaveBeenCalledWith({ startMs: 20_000, endMs: 25_000 })
    await expect.poll(() => t.announce).toHaveBeenCalledWith(LOOP_SELECTED('B part'))
  })

  it('a step to No loop announces it and moves nothing', async () => {
    const t = setup({ loops: [row('a', 1000, 5000)], selectedId: 'a' })
    await button(NEXT_LOOP).click()
    await expect.poll(() => t.playback.select).toHaveBeenCalledWith(null)
    await expect.poll(() => t.announce).toHaveBeenCalledWith(NO_LOOP)
    expect(t.onReveal).not.toHaveBeenCalled()
  })

  it('disables both arrows when told to', async () => {
    setup({ loops: [row('a', 1000, 5000), row('b', 20_000, 25_000)], disabled: true })
    await expect.element(button(PREVIOUS_LOOP)).toHaveAttribute('aria-disabled', 'true')
    await expect.element(button(NEXT_LOOP)).toHaveAttribute('aria-disabled', 'true')
  })
})
