import { useState } from 'react'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { useDeleteAndLeave } from './useDeleteAndLeave'
import { renderWithProviders } from '../test/render'
import { Button } from './Button'
import {
  CANCEL,
  DELETE,
  OK,
  useAlert,
  useConfirm,
  useConfirmWithOption,
  useFailureAlert,
} from './Confirm'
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
    await expect.element(page.getByText('Delete a?')).not.toBeInTheDocument()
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

const OPTION = { action: 'Delete tune and notes' }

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

it.each([
  { density: 'touch', action: OPTION.action, optionChosen: true },
  { density: 'pointer', action: OPTION.action, optionChosen: true },
  { density: 'touch', action: DELETE, optionChosen: false },
  { density: 'pointer', action: DELETE, optionChosen: false },
] as const)(
  'reports which way to go ahead was chosen on $density: $action',
  async ({ density, action, optionChosen }) => {
    const onAnswer = vi.fn()
    renderWithProviders(<OptionPage withOption onAnswer={onAnswer} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await page.getByRole('button', { name: action, exact: true }).click()
    await expect
      .poll(() => onAnswer)
      .toHaveBeenCalledExactlyOnceWith({ confirmed: true, optionChosen })
  },
)

it('starts on Cancel when there are two ways to go ahead, so Return declines', async () => {
  const onAnswer = vi.fn()
  renderWithProviders(<OptionPage withOption onAnswer={onAnswer} />, { density: 'pointer' })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByRole('button', { name: CANCEL })).toHaveFocus()
  await userEvent.keyboard('{Enter}')
  await expect
    .poll(() => onAnswer)
    .toHaveBeenCalledExactlyOnceWith({ confirmed: false, optionChosen: false })
})

it('leaves the option out of a plain confirmation', async () => {
  const onAnswer = vi.fn()
  renderWithProviders(<OptionPage withOption={false} onAnswer={onAnswer} />, {
    density: 'pointer',
  })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByText('It goes.')).toBeVisible()
  expect(page.getByRole('button', { name: OPTION.action }).query()).toBeNull()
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

/** A page whose press asks a question and raises two failures, then leaves the screen. */
function FailingPage() {
  const [open, setOpen] = useState(true)
  return open ? <Failing onLeave={() => setOpen(false)} /> : <p>Left</p>
}

function Failing({ onLeave }: { onLeave: () => void }) {
  const confirm = useConfirm()
  const alertFailure = useFailureAlert()
  return (
    <>
      <Button
        label="Ask and fail"
        onPress={() => {
          void confirm({ title: 'Delete a?', message: 'It goes.', action: DELETE })
          void alertFailure({ title: 'It failed', message: 'First failure.' })
          void alertFailure({ title: 'It failed', message: 'Second failure.' })
        }}
      />
      <Button
        label="Fail and leave"
        onPress={() => {
          void alertFailure({ title: 'It failed', message: 'First failure.' })
          onLeave()
        }}
      />
    </>
  )
}

it.each(['touch', 'pointer'] as const)(
  'shows each failure in turn after the dialog before it on %s',
  async (density) => {
    renderWithProviders(<FailingPage />, { density })
    await page.getByRole('button', { name: 'Ask and fail' }).click()
    await expect.element(page.getByText('It goes.')).toBeVisible()
    expect(page.getByText('First failure.').query()).toBeNull()

    await page.getByRole('button', { name: CANCEL }).click()
    await expect.element(page.getByText('First failure.')).toBeVisible()
    expect(page.getByText('Second failure.').query()).toBeNull()

    await page.getByRole('button', { name: OK }).click()
    await expect.element(page.getByText('Second failure.')).toBeVisible()
    await page.getByRole('button', { name: OK }).click()
    await expect.element(page.getByText('Second failure.')).not.toBeInTheDocument()
  },
)

/** Runs `next` once the first alert has started its exit and not ended it. */
function AlertThen({ next }: { next: 'question' | 'failure' }) {
  const confirm = useConfirm()
  const alertFailure = useFailureAlert()
  return (
    <Button
      label="Fail"
      onPress={async () => {
        await alertFailure({ title: 'It failed', message: 'First failure.' })
        await new Promise(requestAnimationFrame)
        await new Promise(requestAnimationFrame)
        if (next === 'question') {
          void confirm({ title: 'Delete a?', message: 'It goes.', action: DELETE })
          return
        }
        void alertFailure({ title: 'It failed', message: 'Second failure.' })
        await new Promise(requestAnimationFrame)
        // The second press of a double press, which Playwright would hold until the exit ends.
        ;(page.getByRole('button', { name: OK }).query() as HTMLElement | null)?.click()
      }}
    />
  )
}

it.each([
  { density: 'touch', next: 'question', text: 'It goes.' },
  { density: 'pointer', next: 'question', text: 'It goes.' },
  { density: 'touch', next: 'failure', text: 'Second failure.' },
  { density: 'pointer', next: 'failure', text: 'Second failure.' },
] as const)(
  'shows a $next raised while an alert closes, unanswered by a double press, on $density',
  async ({ density, next, text }) => {
    renderWithProviders(<AlertThen next={next} />, { density })
    await page.getByRole('button', { name: 'Fail' }).click()
    await expect.element(page.getByText('First failure.')).toBeVisible()
    await page.getByRole('button', { name: OK }).click()
    await expect.element(page.getByText(text)).toBeInViewport()
    await page.getByRole('button', { name: next === 'question' ? CANCEL : OK }).click()
    await expect.element(page.getByText(text)).not.toBeInTheDocument()
  },
)

it('keeps a failure on screen after the component that raised it is gone', async () => {
  renderWithProviders(<FailingPage />)
  await page.getByRole('button', { name: 'Fail and leave' }).click()
  // An open dialog hides the page from roles, never from text.
  await expect.element(page.getByText('Left')).toBeInTheDocument()
  await expect.element(page.getByText('First failure.')).toBeVisible()
})
