import { useState } from 'react'
import { page } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test/render'
import { elementStill, pollStill } from '../test/stillPoll'
import { Slider } from './Slider'
import { fire } from '../test/gestures'

const format = (n: number) => `${n}%`

function Harness({ start = 65, onChange }: { start?: number; onChange?: (n: number) => void }) {
  const [value, setValue] = useState(start)
  return (
    <div style={{ width: 320 }}>
      <Slider
        label="Volume"
        value={value}
        min={0}
        max={100}
        step={5}
        largeStep={25}
        detent={50}
        snapRange={8}
        format={format}
        decrementLabel="Quieter"
        incrementLabel="Louder"
        onChange={(next) => {
          setValue(next)
          onChange?.(next)
        }}
      />
    </div>
  )
}

const thumb = () => page.getByRole('slider', { name: 'Volume' })
const reading = () => page.getByRole('status', { name: 'Volume' })
const track = () => document.querySelector<HTMLElement>('[data-slider-track]')!
const thumbBox = () => thumb().element().closest('[data-slider-thumb]')!

// Presses the thumb, moves to each fraction of the track in turn, and releases.
function drag(...fractions: number[]) {
  const box = thumbBox().getBoundingClientRect()
  const rect = track().getBoundingClientRect()
  const y = rect.top + rect.height / 2
  fire(thumbBox(), 'pointerdown', { x: box.left + box.width / 2, y })
  for (const fraction of fractions) {
    fire(document, 'pointermove', { x: rect.left + rect.width * fraction, y })
  }
  fire(document, 'pointerup', { x: rect.left + rect.width * fractions.at(-1)!, y })
}

it.each(['pointer', 'touch'] as const)(
  'takes a press on its thumb at %s density',
  async (density) => {
    renderWithProviders(<Harness />, { density })
    await elementStill(thumb()).toBeInTheDocument()
    // The track's press area can lie over the thumb, and a press on either moves the slider.
    const reachesSlider = () => {
      const { left, top, width, height } = thumbBox().getBoundingClientRect()
      return track().contains(document.elementFromPoint(left + width / 2, top + height / 2))
    }
    await pollStill(reachesSlider).toBe(true)
  },
)

it('snaps to the detent when dragged near it', async () => {
  const onChange = vi.fn()
  renderWithProviders(<Harness onChange={onChange} />)
  await elementStill(thumb()).toBeInTheDocument()
  // 60 is outside the snap range of 8, so the drag enters the detent on the way to 55 and 53.
  drag(0.58, 0.54, 0.53)
  await pollStill(() => onChange.mock.calls.map(([v]) => v)).toEqual([60, 50])
  await elementStill(reading()).toHaveTextContent('50%')
})

it('does not snap away from the detent', async () => {
  renderWithProviders(<Harness />)
  await elementStill(thumb()).toBeInTheDocument()
  drag(0.8)
  await elementStill(reading()).toHaveTextContent('80%')
})

it('steps through the detent with the keyboard', async () => {
  const onChange = vi.fn()
  renderWithProviders(<Harness start={45} onChange={onChange} />)
  await elementStill(thumb()).toBeInTheDocument()
  const input = thumb().element() as HTMLElement
  input.focus()
  const press = (key: string) => {
    input.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }))
    input.dispatchEvent(new KeyboardEvent('keyup', { key, bubbles: true, cancelable: true }))
  }
  press('ArrowRight')
  await elementStill(reading()).toHaveTextContent('50%')
  press('ArrowRight')
  await elementStill(reading()).toHaveTextContent('55%')
  expect(onChange.mock.calls.map(([v]) => v)).toEqual([50, 55])
})

it.each([
  [40, 'ArrowRight', 65],
  [37, 'ArrowRight', 60],
  [37, 'ArrowLeft', 15],
])('takes a larger step on the grid from %i with Shift and %s', async (start, key, landed) => {
  const onChange = vi.fn()
  renderWithProviders(<Harness start={start} onChange={onChange} />)
  await elementStill(thumb()).toBeInTheDocument()
  const input = thumb().element() as HTMLElement
  input.focus()
  input.dispatchEvent(
    new KeyboardEvent('keydown', { key, shiftKey: true, bubbles: true, cancelable: true }),
  )
  await pollStill(() => onChange.mock.calls.map(([v]) => v)).toEqual([landed])
})

it('keeps the readout stepper and the track in step', async () => {
  renderWithProviders(<Harness start={65} />)
  await elementStill(thumb()).toBeInTheDocument()
  const left = () => thumbBox().getBoundingClientRect().left
  const before = left()
  ;(page.getByRole('button', { name: 'Louder' }).element() as HTMLElement).click()
  await elementStill(reading()).toHaveTextContent('70%')
  await pollStill(left).toBeGreaterThan(before)
  drag(0.2)
  await elementStill(reading()).toHaveTextContent('20%')
  await elementStill(thumb()).toHaveValue('20')
})

it('names one group, the slider, and keeps the stepper buttons named', async () => {
  renderWithProviders(<Harness />)
  await elementStill(thumb()).toBeInTheDocument()
  expect(page.getByRole('group', { name: 'Volume' }).elements()).toHaveLength(1)
  await elementStill(page.getByRole('button', { name: 'Louder' })).toBeVisible()
  await elementStill(page.getByRole('button', { name: 'Quieter' })).toBeVisible()
})
