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

it.each([
  { name: 'closed', props: {}, state: 'default', open: false, ring: false },
  { name: 'open', props: { expanded: true }, state: 'default', open: true, ring: false },
  { name: 'open and changed', props: { expanded: true }, state: 'changed', open: true, ring: true },
  {
    name: 'changed but closed',
    props: { expanded: false },
    state: 'changed',
    open: false,
    ring: false,
  },
  { name: 'pressed', props: { pressed: true }, state: 'default', open: true, ring: false },
  {
    name: 'pressed with a loop',
    props: { pressed: true },
    state: { kind: 'loop', color: 'a' },
    open: true,
    ring: true,
  },
] as const)('marks a $name tool for the open style', async ({ props, state, open, ring }) => {
  renderWithProviders(
    <ToolButton
      icon={<Gauge aria-hidden />}
      name="Speed"
      caption="Speed"
      state={state}
      onPress={() => {}}
      {...props}
    />,
  )
  const button = page.getByRole('button', { name: 'Speed' })
  await expect.element(button).toBeVisible()
  expect(button.element().hasAttribute('data-open')).toBe(open)
  expect(button.element().hasAttribute('data-ring')).toBe(ring)
})
