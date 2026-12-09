import { Gauge } from 'lucide-react'
import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { ToolButton } from './ToolButton'
import { ToolRow } from './ToolRow'
import { speedCaption } from './toolCaption'

function SpeedTool({ speedPercent }: { speedPercent: number }) {
  const { caption, state } = speedCaption(speedPercent)
  return (
    <ToolRow>
      <ToolButton
        icon={<Gauge aria-hidden />}
        name="Speed"
        caption={caption}
        state={state}
        onPress={() => {}}
      />
    </ToolRow>
  )
}

const circle = (name: string) =>
  page.getByRole('button', { name }).element().querySelector('[data-tool-circle]')!

it('a touch pointer gives each tool a 44 px target', async () => {
  renderWithProviders(<SpeedTool speedPercent={100} />, { density: 'touch' })
  const button = page.getByRole('button', { name: 'Speed' })
  await expect.element(button).toBeVisible()
  const area = () => getComputedStyle(button.element(), '::after')
  await expect.poll(() => parseFloat(area().height)).toBeGreaterThanOrEqual(44)
  expect(parseFloat(area().width)).toBeGreaterThanOrEqual(44)
  expect(circle('Speed').getBoundingClientRect().height).toBeGreaterThanOrEqual(44)
})

it('a fine pointer gives the smaller target from the design tokens', async () => {
  renderWithProviders(<SpeedTool speedPercent={100} />, { density: 'pointer' })
  await expect.element(page.getByRole('button', { name: 'Speed' })).toBeVisible()
  const probe = document.createElement('div')
  probe.style.height = 'var(--size-large)'
  document.body.append(probe)
  const token = probe.getBoundingClientRect().height
  probe.remove()
  expect(circle('Speed').getBoundingClientRect().height).toBe(token)
  expect(token).toBeLessThan(44)
})

it("a changed tool's name includes its value", async () => {
  renderWithProviders(<SpeedTool speedPercent={75} />)
  await expect.element(page.getByRole('button', { name: 'Speed, 75%' })).toBeVisible()
})

it('exposes whether a tool panel is open', async () => {
  renderWithProviders(
    <ToolButton
      icon={<Gauge aria-hidden />}
      name="Speed"
      caption="Speed"
      state="default"
      expanded
      onPress={() => {}}
    />,
  )
  await expect
    .element(page.getByRole('button', { name: 'Speed' }))
    .toHaveAttribute('aria-expanded', 'true')
})
