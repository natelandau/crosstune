import { render, type RenderResult } from '@testing-library/react'
import { useState } from 'react'
import { expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { stampAxes } from '../test/render'
import { ConfirmProvider } from './Confirm'
import { OK } from './confirmCopy'
import { ErrorLine } from './ErrorLine'
import { ShownScope } from './ShownScope'
import { useFailureReport, type ReportFailure } from './useFailureReport'

const FAILURE = { message: 'It was not saved.', alertMessage: 'The note was not saved.' }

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
  return { move: (place: Place) => view.rerender(tree(place)), report: () => report(FAILURE) }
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
