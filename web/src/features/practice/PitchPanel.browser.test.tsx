import { fireEvent, render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { useState } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { PITCH_UNAVAILABLE } from '../player/transportCopy'
import {
  CENTS,
  PITCH_DOWN,
  PITCH_PAUSES_ON_LOCK,
  PITCH_UP,
  PitchPanel,
  SEMITONES,
  type PitchSplit,
} from './PitchPanel'
import { RESET } from './panel'

function Harness({ initial, onChange }: { initial: number; onChange: (v: number) => void }) {
  const [value, setValue] = useState(initial)
  return (
    <PitchPanel
      value={value}
      onChange={(next) => {
        setValue(next)
        onChange(next)
      }}
    />
  )
}

describe('PitchPanel', () => {
  it('combines semitones and cents into one pitch in cents', async () => {
    const onChange = vi.fn()
    render(<Harness initial={0} onChange={onChange} />)
    await userEvent.click(screen.getByRole('button', { name: PITCH_UP }))
    await userEvent.click(screen.getByRole('button', { name: PITCH_UP }))
    fireEvent.change(screen.getByRole('slider', { name: CENTS }), { target: { value: '30' } })
    expect(onChange).toHaveBeenLastCalledWith(230)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('+2')
  })

  it.each([
    [250, '+2', '50'],
    [-250, '\u22122', '-50'],
  ])('splits a pitch of %i cents from elsewhere toward zero', (value, semitones, cents) => {
    render(<PitchPanel value={value} onChange={() => {}} />)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent(semitones)
    expect(screen.getByRole('slider', { name: CENTS })).toHaveValue(cents)
  })

  it('reaches +50 cents without moving the semitones', async () => {
    const onChange = vi.fn()
    render(<Harness initial={200} onChange={onChange} />)
    const cents = screen.getByRole('slider', { name: CENTS })
    fireEvent.change(cents, { target: { value: '50' } })
    expect(onChange).toHaveBeenLastCalledWith(250)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('+2')
    expect(cents).toHaveValue('50')
    fireEvent.change(cents, { target: { value: '40' } })
    fireEvent.change(cents, { target: { value: '50' } })
    expect(onChange).toHaveBeenLastCalledWith(250)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('+2')
    expect(cents).toHaveValue('50')
    await userEvent.click(screen.getByRole('button', { name: PITCH_UP }))
    expect(onChange).toHaveBeenLastCalledWith(350)
  })

  it('keeps the split chosen when the panel opens again', () => {
    let held: PitchSplit | null = null
    const hold = (split: PitchSplit) => {
      held = split
    }
    const { unmount } = render(<PitchPanel value={300} onChange={vi.fn()} onSplit={hold} />)
    fireEvent.change(screen.getByRole('slider', { name: CENTS }), { target: { value: '-50' } })
    unmount()
    render(<PitchPanel value={250} onChange={vi.fn()} heldSplit={held} onSplit={hold} />)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('+3')
    expect(screen.getByRole('slider', { name: CENTS })).toHaveValue('-50')
  })

  it('follows a pitch changed from elsewhere', () => {
    const { rerender } = render(<PitchPanel value={250} onChange={vi.fn()} />)
    rerender(<PitchPanel value={-170} onChange={vi.fn()} />)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('\u22122')
    expect(screen.getByRole('slider', { name: CENTS })).toHaveValue('30')
  })

  it('splits a stored pitch into semitones and cents', () => {
    render(<PitchPanel value={-170} onChange={vi.fn()} />)
    expect(screen.getByRole('status', { name: SEMITONES })).toHaveTextContent('\u22122')
    expect(screen.getByRole('slider', { name: CENTS })).toHaveValue('30')
  })

  it('stops the semitones at 12 either way', async () => {
    const onChange = vi.fn()
    render(<Harness initial={-1150} onChange={onChange} />)
    // -1150 reads as -11 semitones and -50 cents.
    await userEvent.click(screen.getByRole('button', { name: PITCH_DOWN }))
    expect(onChange).toHaveBeenLastCalledWith(-1200)
    expect(screen.getByRole('button', { name: PITCH_DOWN })).toHaveAttribute(
      'aria-disabled',
      'true',
    )
  })

  it('never goes past a full octave with cents added', () => {
    const onChange = vi.fn()
    render(<PitchPanel value={1200} onChange={onChange} />)
    fireEvent.change(screen.getByRole('slider', { name: CENTS }), { target: { value: '40' } })
    expect(onChange).toHaveBeenLastCalledWith(1200)
  })

  it('resets to no shift', async () => {
    const onChange = vi.fn()
    render(<Harness initial={230} onChange={onChange} />)
    await userEvent.click(screen.getByRole('button', { name: RESET }))
    expect(onChange).toHaveBeenLastCalledWith(0)
  })

  it('announces that pitch shift is unavailable only once it is', () => {
    const { rerender } = render(<PitchPanel value={200} onChange={vi.fn()} />)
    const placeholder = screen.getByText(PITCH_UNAVAILABLE)
    expect(placeholder).not.toBeVisible()
    rerender(<PitchPanel value={200} onChange={vi.fn()} unavailable />)
    const notice = screen.getByText(PITCH_UNAVAILABLE)
    expect(notice).toBeVisible()
    expect(notice).not.toHaveAttribute('aria-hidden')
    expect(notice.closest('[role="status"]')).not.toBeNull()
    // Screen readers announce a node added to a live region, not an unhidden one.
    expect(notice).not.toBe(placeholder)
  })

  it('warns that pitch-shifted playback pauses on lock only when asked to', () => {
    const { unmount } = render(<PitchPanel value={0} onChange={vi.fn()} />)
    expect(screen.queryByText(PITCH_PAUSES_ON_LOCK)).not.toBeInTheDocument()
    unmount()
    render(<PitchPanel value={0} onChange={vi.fn()} lockNotice />)
    expect(screen.getByText(PITCH_PAUSES_ON_LOCK)).toBeInTheDocument()
  })
})
