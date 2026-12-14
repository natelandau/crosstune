import { expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { renderWithProviders } from '../../test/render'
import { ButtonRow } from './ButtonRow'
import { Group } from './Group'

function mount(density: 'touch' | 'pointer', onPress = vi.fn()) {
  renderWithProviders(
    <div style={{ width: 360 }}>
      <Group>
        <ButtonRow
          title="Synced"
          description="Last synced 2 min ago"
          button={{ label: 'Sync Now', onPress }}
        />
      </Group>
    </div>,
    { density },
  )
  return onPress
}

it.each(['pointer', 'touch'] as const)('runs the button on %s', async (density) => {
  const onPress = mount(density)
  await expect.element(page.getByRole('button', { name: 'Sync Now' })).toBeVisible()
  await page.getByRole('button', { name: 'Sync Now' }).click()
  await expect.poll(() => onPress).toHaveBeenCalledOnce()
})

it('has exactly one button', async () => {
  renderWithProviders(
    <Group>
      <ButtonRow
        description="Save a copy of everything to a file."
        button={{ label: 'Export', onPress: () => {} }}
      />
    </Group>,
  )
  await expect.element(page.getByRole('button', { name: 'Export' })).toBeVisible()
  expect(page.getByRole('button').elements()).toHaveLength(1)
})

it("reads its description as the button's description", async () => {
  renderWithProviders(
    <Group>
      <ButtonRow
        description={
          <>
            Save a copy. <a href="https://example.com">More Info</a>
          </>
        }
        button={{ label: 'Export', onPress: () => {} }}
      />
    </Group>,
  )
  const button = page.getByRole('button', { name: 'Export' })
  await expect.element(button).toHaveAccessibleDescription('Save a copy. More Info')
  // The link inside the description stays its own control.
  await expect.element(page.getByRole('link', { name: 'More Info' })).toBeVisible()
})

it("describes a title-only row's button by its title", async () => {
  renderWithProviders(
    <div style={{ width: 360 }}>
      <Group>
        <ButtonRow
          title="Location"
          button={{ label: 'Clear Location', variant: 'destructive', onPress: () => {} }}
        />
      </Group>
    </div>,
    { density: 'pointer' },
  )
  const button = page.getByRole('button', { name: 'Clear Location' })
  await expect.element(button).toBeVisible()
  await expect.element(button).toHaveAccessibleDescription('Location')
})

it("reads its title before its description as the button's description", async () => {
  renderWithProviders(
    <Group>
      <ButtonRow
        title="Synced"
        description="Last synced 2 min ago"
        button={{ label: 'Sync Now', onPress: () => {} }}
      />
    </Group>,
  )
  await expect
    .element(page.getByRole('button', { name: 'Sync Now' }))
    .toHaveAccessibleDescription('Synced Last synced 2 min ago')
})
