import { MotionConfig } from 'motion/react'
import { useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { renderWithProviders } from '../test/render'
import { SegmentedChoice } from './SegmentedChoice'

type Id = 'a' | 'b' | 'c'

const SEGMENTS = [
  { id: 'a', label: 'Alpha' },
  { id: 'b', label: 'Beta' },
  { id: 'c', label: 'Gamma' },
] as const

function Harness({
  fill,
  width = 600,
  start = 'a',
  onChange,
}: {
  fill?: boolean
  width?: number
  start?: Id | null
  onChange?: (next: Id) => void
}) {
  const [selected, setSelected] = useState<Id | null>(start)
  return (
    <div style={{ width }}>
      <SegmentedChoice
        label="Letters"
        segments={SEGMENTS}
        selected={selected}
        onChange={(next) => {
          setSelected(next)
          onChange?.(next)
        }}
        fill={fill}
      />
    </div>
  )
}

const group = () => page.getByRole('radiogroup', { name: 'Letters' })
const option = (name: string) => group().getByRole('radio', { name, exact: true })
const pill = () => group().element().querySelector<HTMLElement>('[data-segment-pill]')

const box = (name: string) => {
  const rect = option(name).element().getBoundingClientRect()
  return { x: Math.round(rect.x), width: Math.round(rect.width) }
}

it('moves the pill without sliding under reduced motion', async () => {
  renderWithProviders(
    <MotionConfig reducedMotion="always">
      <Harness />
    </MotionConfig>,
  )
  await expect.element(option('Alpha')).toBeChecked()
  const pillBox = () => {
    const rect = pill()?.getBoundingClientRect()
    return { x: rect?.x ?? NaN, width: rect?.width ?? NaN }
  }
  // The pill sits inside the track's padding, so it lines up with a segment to the pixel.
  const near = (a: { x: number; width: number }, b: { x: number; width: number }) =>
    Math.abs(a.x - b.x) <= 1 && Math.abs(a.width - b.width) <= 1
  await expect.poll(() => near(pillBox(), box('Alpha'))).toBe(true)
  const start = pillBox()
  const end = box('Beta')
  expect(Math.abs(end.width - start.width)).toBeGreaterThan(2)
  const seen: { x: number; width: number }[] = []
  const observer = new MutationObserver(() => seen.push(pillBox()))
  observer.observe(pill()!, { attributes: true, attributeFilter: ['style'] })
  onTestFinished(() => observer.disconnect())
  await option('Beta').click()
  await expect.poll(() => near(pillBox(), end)).toBe(true)
  expect(seen.filter((at) => !near(at, start) && !near(at, end))).toEqual([])
})

it('draws no pill while nothing is chosen, and chooses on a press', async () => {
  const onChange = vi.fn()
  renderWithProviders(<Harness start={null} onChange={onChange} />)
  await expect.element(group()).toBeVisible()
  for (const { label } of SEGMENTS) await expect.element(option(label)).not.toBeChecked()
  expect(pill()).toBeNull()
  await option('Beta').click()
  await expect.element(option('Beta')).toBeChecked()
  await expect.element(group().getByCss('[data-segment-pill]')).toBeInTheDocument()
  expect(onChange.mock.calls).toEqual([['b']])
})

it('sends one change for a click while another segment has focus', async () => {
  const onChange = vi.fn()
  renderWithProviders(<Harness onChange={onChange} />)
  await option('Alpha').click()
  await expect.element(option('Alpha')).toHaveFocus()
  await option('Gamma').click()
  await expect.element(option('Gamma')).toBeChecked()
  await expect.poll(() => onChange.mock.calls).toEqual([['c']])
})

it('sends one change for a click when the parent has not rendered it yet', async () => {
  const onChange = vi.fn()
  renderWithProviders(
    <SegmentedChoice label="Letters" segments={SEGMENTS} selected="a" onChange={onChange} />,
  )
  await option('Alpha').click()
  await expect.element(option('Alpha')).toHaveFocus()
  await option('Gamma').click()
  await expect.poll(() => onChange.mock.calls.length).toBeGreaterThan(0)
  await expect.element(option('Gamma')).toHaveFocus()
  expect(onChange.mock.calls).toEqual([['c']])
})

it('moves the selection with arrow keys', async () => {
  renderWithProviders(<Harness />)
  await option('Alpha').click()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(option('Beta')).toBeChecked()
  await expect.element(option('Beta')).toHaveFocus()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(option('Gamma')).toBeChecked()
  await userEvent.keyboard('{ArrowLeft}')
  await expect.element(option('Beta')).toBeChecked()
})
