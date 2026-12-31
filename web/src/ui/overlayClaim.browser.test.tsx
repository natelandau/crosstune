import { useEffect, useState } from 'react'
import { expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { readBackEntries } from './backEntries'
import { renderWithProviders } from '../test/render'
import { Picker } from './form/Picker'
import { SuggestField } from './form/SuggestField'
import { useOverlayClaim } from './overlayClaim'

/** Shows a claimed overlay, and hands `onHide` the way to take it off the page. */
function ClaimHost({ onHide }: { onHide: (hide: () => void) => void }) {
  const [shown, setShown] = useState(true)
  useEffect(() => onHide(() => setShown(false)), [onHide])
  return shown ? <Claimed /> : null
}

function Claimed() {
  useOverlayClaim({ coversShell: true })
  return <div role="dialog" aria-label="Claimed" />
}

it('lets go in the same commit that takes the overlay off the page', async () => {
  let hide = () => {}
  renderWithProviders(<ClaimHost onHide={(handed) => (hide = handed)} />)
  await expect.element(page.getByRole('dialog', { name: 'Claimed' })).toBeInTheDocument()
  await expect.poll(() => readBackEntries().length).toBe(1)
  // A mutation observer runs as soon as the commit's task ends, before React's passive effects,
  // which a busy page can run later. Anything that reads the stack in that gap, such as a key
  // listener, must already see the overlay gone.
  const heldAfterRemoval = new Promise<number>((resolve) => {
    const observer = new MutationObserver(() => {
      if (document.querySelector('[aria-label="Claimed"]')) return
      observer.disconnect()
      resolve(readBackEntries().length)
    })
    observer.observe(document.body, { childList: true, subtree: true })
  })
  // From a timer, so the update is not a discrete one, whose effects React flushes at once.
  setTimeout(() => hide())
  expect(await heldAfterRemoval).toBe(0)
})

const overlayEntries = () => readBackEntries().filter((entry) => entry.layer === 'overlay').length

it('claims only while a picker or suggest field shows its list', async () => {
  renderWithProviders(
    <>
      <Picker
        label="Type"
        value={null}
        options={[{ id: 'reel', label: 'reel' }]}
        emptyLabel="Any"
        onChange={() => {}}
      />
      <SuggestField label="Composer" value="" suggestions={['Ed Haley']} onChange={() => {}} />
    </>,
  )
  await expect.element(page.getByRole('combobox', { name: 'Composer' })).toBeVisible()
  await expect.poll(overlayEntries).toBe(0)

  await page.getByRole('button', { name: /Type/ }).click()
  await expect.element(page.getByRole('option', { name: 'reel' })).toBeVisible()
  await expect.poll(overlayEntries).toBe(1)
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('option', { name: 'reel' })).not.toBeInTheDocument()
  await expect.poll(overlayEntries).toBe(0)

  await page.getByRole('combobox', { name: 'Composer' }).click()
  await expect.element(page.getByRole('option', { name: 'Ed Haley' })).toBeVisible()
  await expect.poll(overlayEntries).toBe(1)
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('option', { name: 'Ed Haley' })).not.toBeInTheDocument()
  await expect.poll(overlayEntries).toBe(0)
})
