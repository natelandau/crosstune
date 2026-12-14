import { Lightbulb } from 'lucide-react'
import { useRef, useState } from 'react'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { renderWithProviders } from '../test/render'
import { CLOSE_TIP, TipCard } from './TipCard'

const TITLE = 'A title'
const LINE = 'A line that explains.'

it('names its close button, which closes the tip', async () => {
  const onClose = vi.fn()
  renderWithProviders(<TipCard icon={Lightbulb} title={TITLE} line={LINE} onClose={onClose} />)
  await page.getByRole('button', { name: CLOSE_TIP }).click()
  await expect.poll(() => onClose).toHaveBeenCalledOnce()
})

it.each([
  ['its title and line', LINE, `${TITLE}${LINE}`],
  ['only its title without a line', undefined, TITLE],
])('shows %s', async (_case, line, text) => {
  renderWithProviders(<TipCard icon={Lightbulb} title={TITLE} line={line} onClose={() => {}} />)
  const words = page.getByText(TITLE, { exact: true }).element().parentElement
  await expect.poll(() => words?.textContent).toBe(text)
})

/**
 * A control the tip explains, the tip, a hidden control, and the next shown control, with the tip
 * removed on close.
 */
function Explained({ returnsToControl }: { returnsToControl: boolean }) {
  const control = useRef<HTMLButtonElement>(null)
  const [shown, setShown] = useState(true)
  return (
    <>
      <button ref={control}>Explained</button>
      {shown && (
        <TipCard
          icon={Lightbulb}
          title={TITLE}
          line={LINE}
          onClose={() => setShown(false)}
          returnFocusRef={returnsToControl ? control : undefined}
        />
      )}
      <button hidden>Hidden</button>
      <button>Next</button>
    </>
  )
}

it.each([
  ['the control it explains', true, 'Explained'],
  ['the next shown control without one', false, 'Next'],
])('moves focus to %s as it closes', async (_case, returnsToControl, focused) => {
  renderWithProviders(<Explained returnsToControl={returnsToControl} />)
  page.getByRole('button', { name: CLOSE_TIP }).element().focus()
  await userEvent.keyboard('{Enter}')
  await expect.element(page.getByRole('button', { name: CLOSE_TIP })).not.toBeInTheDocument()
  await expect.element(page.getByRole('button', { name: focused })).toHaveFocus()
})
