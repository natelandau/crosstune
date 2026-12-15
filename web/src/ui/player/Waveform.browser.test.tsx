import { render } from '@testing-library/react'
import { useState } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { Moving } from '../moving'
import { SEEK_LABEL, Waveform } from './Waveform'
import { BAR_STEP, BAR_WIDTH } from './waveformBars'

function Harness({ onSeek, disabled }: { onSeek: (ms: number) => void; disabled?: boolean }) {
  const [position, setPosition] = useState(20_000)
  return (
    <div style={{ width: 300 }}>
      <Waveform
        size="scrubber"
        peaks={null}
        disabled={disabled}
        lengthMs={60_000}
        positionMs={position}
        onSeek={(ms) => {
          setPosition(ms)
          onSeek(ms)
        }}
      />
    </div>
  )
}

/** Whether the canvas has paint at `x` CSS pixels, halfway down. */
function paintedAt(x: number): boolean {
  const canvas = document.querySelector('canvas')!
  const scale = window.devicePixelRatio || 1
  const [, , , alpha] = canvas
    .getContext('2d')!
    .getImageData(Math.floor(x * scale), Math.floor((canvas.clientHeight / 2) * scale), 1, 1).data
  return alpha! > 0
}

/** A position that moves outside React, and how to move it. */
function movingPosition(startMs: number) {
  let ms = startMs
  const listeners = new Set<() => void>()
  const position: Moving<number> = {
    get: () => ms,
    subscribe: (fn) => {
      listeners.add(fn)
      return () => listeners.delete(fn)
    },
  }
  const moveTo = (next: number) => {
    ms = next
    listeners.forEach((fn) => fn())
  }
  return { position, moveTo }
}

/** Where the playhead's middle sits, as a share of the waveform's width; null while it is hidden. */
function playheadShare(): number | null {
  const line = document.querySelector<HTMLElement>('[data-playhead]')
  const bars = document.querySelector<HTMLElement>('[role="slider"]')!.getBoundingClientRect()
  if (!line || line.hidden) return null
  const box = line.getBoundingClientRect()
  return (box.left + box.width / 2 - bars.left) / bars.width
}

describe('Waveform', () => {
  it.each([
    { size: 'scrubber' as const, peaks: null },
    { size: 'strip' as const, peaks: { pointsPerSecond: 1, values: new Uint8Array(60).fill(128) } },
  ])('the $size draws a playhead that follows a moving position', async ({ size, peaks }) => {
    const { position, moveTo } = movingPosition(15_000)
    render(
      <div style={{ width: 300 }}>
        <Waveform
          size={size}
          peaks={peaks}
          lengthMs={60_000}
          positionMs={position}
          onSeek={vi.fn()}
        />
      </div>,
    )
    await expect.poll(playheadShare).toBeCloseTo(0.25, 2)
    expect(document.querySelector('[data-playhead]')!.getAttribute('aria-hidden')).toBe('true')
    moveTo(45_000)
    expect(playheadShare()).toBeCloseTo(0.75, 2)
    moveTo(90_000)
    expect(playheadShare()).toBeNull()
  })

  it('scrubber is a slider named by label with value text "0:42 of 3:10"', async () => {
    render(
      <div style={{ width: 300 }}>
        <Waveform
          size="scrubber"
          peaks={null}
          label="Recording position"
          lengthMs={190_000}
          positionMs={42_000}
          onSeek={vi.fn()}
        />
      </div>,
    )
    const slider = page.getByRole('slider', { name: 'Recording position' })
    await expect.element(slider).toHaveAttribute('aria-valuetext', '0:42 of 3:10')
    await expect.element(slider).toHaveAttribute('aria-valuemax', '190000')
  })

  it('live size draws the newest level at the right edge', async () => {
    render(
      <div style={{ width: 300 }}>
        <Waveform size="live" levels={[0.5]} />
      </div>,
    )
    // The one bar sits a bar step in from the right edge.
    await expect.poll(() => paintedAt(300 - BAR_STEP + BAR_WIDTH / 2)).toBe(true)
    expect(paintedAt(BAR_WIDTH / 2)).toBe(false)
  })

  it('stays out of the tab order and the accessibility tree when decorative', async () => {
    render(
      <div style={{ width: 300 }}>
        <Waveform size="scrubber" peaks={null} lengthMs={60_000} positionMs={0} decorative />
      </div>,
    )
    expect(page.getByRole('slider').elements()).toHaveLength(0)
    const bars = document.querySelector<HTMLElement>('[role="slider"]')!
    expect(bars.tabIndex).toBe(-1)
    expect(bars.getAttribute('aria-hidden')).toBe('true')
  })

  it('every scan and waveform element carries ph-no-capture', async () => {
    render(<Harness onSeek={vi.fn()} />)
    await expect.element(page.getByRole('slider', { name: SEEK_LABEL })).toBeVisible()
    await expect.poll(() => document.querySelector('canvas.ph-no-capture')).not.toBeNull()
  })

  it('seeks to where it is clicked', async () => {
    const onSeek = vi.fn()
    render(<Harness onSeek={onSeek} />)
    const slider = page.getByRole('slider', { name: SEEK_LABEL })
    const width = slider.element().getBoundingClientRect().width
    await slider.click({ position: { x: width * 0.75, y: 10 } })
    await expect.poll(() => onSeek).toHaveBeenCalled()
    const ms = onSeek.mock.lastCall![0] as number
    expect(ms).toBeGreaterThan(44_000)
    expect(ms).toBeLessThan(46_000)
  })

  /** Drags a touch from the middle of the slider by `dx` and `dy`, in ten steps. */
  function touchDrag(element: Element, dx: number, dy: number) {
    const box = element.getBoundingClientRect()
    const start = { x: box.left + box.width / 2, y: box.top + box.height / 2 }
    const touch = (type: string, x: number, y: number) =>
      element.dispatchEvent(
        new PointerEvent(type, {
          bubbles: true,
          pointerType: 'touch',
          isPrimary: true,
          pointerId: 5,
          clientX: x,
          clientY: y,
        }),
      )
    touch('pointerdown', start.x, start.y)
    for (let step = 1; step <= 10; step++) {
      touch('pointermove', start.x + (dx * step) / 10, start.y + (dy * step) / 10)
    }
    touch('pointerup', start.x + dx, start.y + dy)
  }

  it('leaves the position where it was on a mostly vertical touch drag', async () => {
    render(<Harness onSeek={vi.fn()} />)
    const slider = page.getByRole('slider', { name: SEEK_LABEL })
    await expect.element(slider).toHaveAttribute('aria-valuenow', '20000')
    touchDrag(slider.element(), 6, 60)
    await expect.element(slider).toHaveAttribute('aria-valuenow', '20000')
  })

  it('seeks on a sideways touch drag', async () => {
    render(<Harness onSeek={vi.fn()} />)
    const slider = page.getByRole('slider', { name: SEEK_LABEL })
    await expect.element(slider).toHaveAttribute('aria-valuenow', '20000')
    // From the middle a quarter of the width right: three quarters through the minute.
    touchDrag(slider.element(), slider.element().getBoundingClientRect().width / 4, 6)
    await expect
      .poll(() => Number(slider.element().getAttribute('aria-valuenow')))
      .toBeGreaterThan(44_000)
    expect(Number(slider.element().getAttribute('aria-valuenow'))).toBeLessThan(46_000)
  })

  it('skips 5 seconds with the arrow keys, clamped to the recording', async () => {
    const onSeek = vi.fn()
    render(<Harness onSeek={onSeek} />)
    const slider = page.getByRole('slider', { name: SEEK_LABEL })
    ;(slider.element() as HTMLElement).focus()
    await userEvent.keyboard('{ArrowRight}')
    await expect.poll(() => onSeek).toHaveBeenLastCalledWith(25_000)
    await userEvent.keyboard('{ArrowLeft}')
    await userEvent.keyboard('{ArrowLeft}')
    await expect.poll(() => onSeek).toHaveBeenLastCalledWith(15_000)
    await userEvent.keyboard('{Home}')
    await expect.poll(() => onSeek).toHaveBeenLastCalledWith(0)
    await userEvent.keyboard('{ArrowLeft}')
    await expect.poll(() => onSeek).toHaveBeenLastCalledWith(0)
  })

  it('repaints its bars when the color scheme switches', async () => {
    const style = document.createElement('style')
    style.textContent = ":root[data-scheme='dark'] { --waveform-played: rgb(255, 0, 0); }"
    document.head.append(style)
    try {
      render(<Harness onSeek={vi.fn()} />)
      const canvas = document.querySelector('canvas')!
      // A pixel inside the played part, a third of the way along at 20 of 60 seconds.
      const played = () => {
        const scale = window.devicePixelRatio || 1
        const context = canvas.getContext('2d')!
        const x = Math.floor(10 * scale)
        const y = Math.floor((canvas.clientHeight / 2) * scale)
        const [red, , , alpha] = context.getImageData(x, y, 1, 1).data
        return { red, painted: alpha! > 0 }
      }
      await expect.poll(() => played().painted).toBe(true)
      expect(played().red).not.toBe(255)
      document.documentElement.dataset.scheme = 'dark'
      await expect.poll(played).toEqual({ red: 255, painted: true })
    } finally {
      delete document.documentElement.dataset.scheme
      style.remove()
    }
  })

  it('neither seeks nor offers to while there is no audio', async () => {
    const onSeek = vi.fn()
    render(<Harness onSeek={onSeek} disabled />)
    const slider = page.getByRole('slider', { name: SEEK_LABEL })
    await expect.element(slider).toHaveAttribute('aria-disabled', 'true')
    await slider.click({ force: true })
    ;(slider.element() as HTMLElement).focus()
    await userEvent.keyboard('{ArrowRight}')
    expect(onSeek).not.toHaveBeenCalled()
  })
})
