import { useState } from 'react'
import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { useDeleteAndLeave } from './useDeleteAndLeave'
import { renderWithProviders } from '../test/render'
import { Button } from './Button'
import { CANCEL, DELETE, OK, useAlert, useConfirm, useConfirmWithOption } from './Confirm'
import type { ActionTone } from './buttonTone'
import type { ConfirmAnswer } from './confirmQuestion'

/** A page that deletes the tune it shows, as the tune page does. */
function Page({ remove, leave }: { remove: (id: string) => void; leave: () => void }) {
  const [tuneId, setTuneId] = useState('a')
  const confirm = useConfirmWithOption()
  const { start } = useDeleteAndLeave({
    confirm,
    remove: async () => remove(tuneId),
    leave,
    subject: tuneId,
  })
  return (
    <>
      <p>Showing {tuneId}</p>
      <Button
        label="Delete tune"
        onPress={() =>
          void start(tuneId, { title: `Delete ${tuneId}?`, message: 'It goes.', action: DELETE })
        }
      />
      <Button label="Open b" onPress={() => setTuneId('b')} />
    </>
  )
}

it.each(['touch', 'pointer'] as const)(
  'closes the question when its tune is left, and the next tune asks normally on %s',
  async (density) => {
    const remove = vi.fn()
    const leave = vi.fn()
    renderWithProviders(<Page remove={remove} leave={leave} />, { density })
    await page.getByRole('button', { name: 'Delete tune' }).click()
    await expect.element(page.getByText('Delete a?')).toBeVisible()
    // An open dialog makes the page inert to a real click, so the test clicks the button itself.
    ;(
      page.getByRole('button', { name: 'Open b', includeHidden: true }).element() as HTMLElement
    ).click()
    await expect.element(page.getByText('Showing b')).toBeVisible()
    await expect.poll(() => page.getByText('Delete a?').query()).toBeNull()
    expect(remove).not.toHaveBeenCalled()

    await page.getByRole('button', { name: 'Delete tune' }).click()
    await expect.element(page.getByText('Delete b?')).toBeVisible()
    await page.getByRole('button', { name: DELETE }).click()
    await expect.poll(() => remove).toHaveBeenCalledExactlyOnceWith('b')
    await expect.poll(() => leave).toHaveBeenCalledOnce()
  },
)

function AlertPage({ onClosed }: { onClosed: () => void }) {
  const alert = useAlert()
  return (
    <Button
      label="Fail"
      onPress={() => void alert({ title: 'It failed', message: 'Try again.' }).then(onClosed)}
    />
  )
}

it.each(['touch', 'pointer'] as const)(
  'an alert offers OK alone and resolves once OK closes it on %s',
  async (density) => {
    const onClosed = vi.fn()
    renderWithProviders(<AlertPage onClosed={onClosed} />, { density })
    await page.getByRole('button', { name: 'Fail' }).click()

    await expect.element(page.getByText('Try again.')).toBeVisible()
    expect(page.getByRole('button', { name: CANCEL }).query()).toBeNull()
    await page.getByRole('button', { name: OK }).click()

    await expect.poll(() => onClosed).toHaveBeenCalledOnce()
    await expect.element(page.getByText('Try again.')).not.toBeInTheDocument()
  },
)

const OPTION = {
  label: 'Also delete its notes',
  selectedAction: 'Delete tune and notes',
  selectedMessage: 'It goes with its notes.',
}

function OptionPage({
  withOption,
  onAnswer,
}: {
  withOption: boolean
  onAnswer: (answer: ConfirmAnswer | boolean) => void
}) {
  const confirmWithOption = useConfirmWithOption()
  const confirm = useConfirm()
  const question = { title: 'Delete a?', message: 'It goes.', action: DELETE, option: OPTION }
  return (
    <Button
      label="Ask"
      onPress={() =>
        void (withOption ? confirmWithOption(question) : confirm(question)).then(onAnswer)
      }
    />
  )
}

it.each(['touch', 'pointer'] as const)(
  'reports the option checked through its label on %s',
  async (density) => {
    const onAnswer = vi.fn()
    renderWithProviders(<OptionPage withOption onAnswer={onAnswer} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    const box = page.getByRole('checkbox', { name: OPTION.label })
    await expect.element(box).not.toBeChecked()
    await page.getByText(OPTION.label).click()
    await expect.element(box).toBeChecked()
    await page.getByRole('button', { name: OPTION.selectedAction }).click()
    await expect
      .poll(() => onAnswer)
      .toHaveBeenCalledExactlyOnceWith({ confirmed: true, optionSelected: true })
  },
)

it('leaves the option out of a plain confirmation', async () => {
  const onAnswer = vi.fn()
  renderWithProviders(<OptionPage withOption={false} onAnswer={onAnswer} />, {
    density: 'pointer',
  })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByText('It goes.')).toBeVisible()
  expect(page.getByRole('checkbox').query()).toBeNull()
  await page.getByRole('button', { name: DELETE }).click()
  await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(true)
})

function TonePage({ tone }: { tone: ActionTone }) {
  const confirm = useConfirm()
  return (
    <Button
      label="Ask"
      onPress={() => void confirm({ title: 'Go on?', message: 'It changes.', action: 'Go', tone })}
    />
  )
}

it.each<[ActionTone, string]>([
  ['danger', CANCEL],
  ['warning', CANCEL],
  ['neutral', 'Go'],
])('starts focus on the default choice of a %s question', async (tone, focused) => {
  renderWithProviders(<TonePage tone={tone} />, { density: 'pointer' })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByRole('button', { name: focused })).toHaveFocus()
})
