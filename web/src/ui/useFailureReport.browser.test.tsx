import * as Sentry from '@sentry/react'
import { render, type RenderResult } from '@testing-library/react'
import { useState } from 'react'
import Dexie from 'dexie'
import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { TUNE_NOT_FOUND } from '../commands/messages'
import { stampAxes } from '../test/render'
import { ConfirmProvider } from './Confirm'
import { OK } from './confirmCopy'
import { ErrorLine } from './ErrorLine'
import { ShownScope } from './ShownScope'
import { useFailureReport, type ReportFailure } from './useFailureReport'

vi.mock('@sentry/react', { spy: true })

const FAILURE = {
  message: 'It was not saved.',
  alertMessage: 'The note was not saved.',
  cause: null,
}

function Screen({ onReport }: { onReport: (report: ReportFailure) => void }) {
  const [error, setError] = useState<string | null>(null)
  onReport(useFailureReport(setError))
  return <ErrorLine error={error} place="inline" />
}

type Place = 'open' | 'covered' | 'gone'

function setup() {
  stampAxes({ density: 'pointer' })
  let report!: ReportFailure
  const tree = (place: Place) => (
    <ConfirmProvider>
      <ShownScope shown={place !== 'covered'}>
        {place !== 'gone' && <Screen onReport={(given) => (report = given)} />}
      </ShownScope>
    </ConfirmProvider>
  )
  const view: RenderResult = render(tree('open'))
  return {
    move: (place: Place) => view.rerender(tree(place)),
    report: (cause: unknown = null) => report({ ...FAILURE, cause }),
  }
}

const line = () => page.getByRole('alert')
const alert = () => page.getByRole('alertdialog')

it('shows a failure on the screen that is still open', async () => {
  const { report } = setup()
  await report()
  await expect.element(line()).toHaveTextContent(FAILURE.message)
  expect(alert().query()).toBeNull()
})

it.each(['covered', 'gone'] as const)(
  'shows a failure in an alert once its screen is %s, until OK closes it',
  async (place) => {
    const { move, report } = setup()
    move(place)
    const closed = report()
    await expect.element(alert()).toHaveTextContent(FAILURE.alertMessage)
    expect(line().query()).toBeNull()
    await alert().getByRole('button', { name: OK }).click()
    await closed
    await expect.element(alert()).not.toBeInTheDocument()
  },
)

it('shows a failure inline again once its screen is back', async () => {
  const { move, report } = setup()
  move('covered')
  move('open')
  await report()
  await expect.element(line()).toHaveTextContent(FAILURE.message)
})

it.each([
  { cause: new Error('Disk full'), recorded: 1, name: 'an error nobody expects' },
  { cause: new Error(TUNE_NOT_FOUND), recorded: 0, name: 'a row that is gone' },
  { cause: new Dexie.DatabaseClosedError(), recorded: 0, name: 'a database closed by sign-out' },
  { cause: null, recorded: 0, name: 'a result with no error' },
])('records $name $recorded times', async ({ cause, recorded }) => {
  const capture = vi.mocked(Sentry.captureException).mockReturnValue('')
  const { move, report } = setup()
  await report(cause)
  expect(capture.mock.calls).toEqual(recorded ? [[cause]] : [])

  // An alert records as the line does.
  capture.mockClear()
  move('gone')
  void report(cause)
  await expect.element(alert()).toBeVisible()
  expect(capture.mock.calls).toEqual(recorded ? [[cause]] : [])
})
