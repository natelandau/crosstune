import { page } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { TabPage } from './TabPage'

it('a tab with no letter or number cannot be chosen', async () => {
  const tabs = [
    { name: 'Tunes', rows: [['Tune'], ['Lost Girl']] },
    { name: 'Lines', rows: [['-', '--'], ['***']] },
  ]
  renderWithProviders(
    <TabPage title="My Tunes" workbook={{ tabs, date1904: false }} onChoose={vi.fn()} />,
  )
  await expect.element(page.getByRole('button', { name: 'Tunes' })).toBeEnabled()
  await expect.element(page.getByRole('button', { name: 'Lines' })).toBeDisabled()
})
