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

it.each([
  { case: 'its title', title: 'Location', description: undefined, expected: 'Location' },
  {
    case: 'its description',
    title: undefined,
    description: (
      <>
        Save a copy. <a href="https://example.com">More Info</a>
      </>
    ),
    expected: 'Save a copy. More Info',
  },
  {
    case: 'its title, then its description',
    title: 'Synced',
    description: 'Last synced 2 min ago',
    expected: 'Synced Last synced 2 min ago',
  },
])("reads $case as the button's description", async ({ title, description, expected }) => {
  renderWithProviders(
    <Group>
      <ButtonRow
        title={title}
        description={description}
        button={{ label: 'Export', onPress: () => {} }}
      />
    </Group>,
  )
  await expect
    .element(page.getByRole('button', { name: 'Export' }))
    .toHaveAccessibleDescription(expected)
})

it('keeps a link in its description as its own control', async () => {
  renderWithProviders(
    <Group>
      <ButtonRow
        description={<a href="https://example.com">More Info</a>}
        button={{ label: 'Export', onPress: () => {} }}
      />
    </Group>,
  )
  await expect.element(page.getByRole('link', { name: 'More Info' })).toBeVisible()
})
