import { useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { afterAll, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../../test/render'
import { holdMotionClock, motionFrames } from '../../test/motionClock'
import { DONE } from '../confirmCopy'
import { NOT_SET } from '../fieldCopy'
import { SHEET } from '../sheetGeometry'
import { useAttributeEdit } from './AttributeEditor'
import { AttributesCard, type AttributeCardRow } from './AttributesCard'

afterAll(async () => {
  await page.viewport(390, 844)
})

const WIDE = { width: 1280, height: 800, density: 'pointer' } as const

function renderCard(rows: AttributeCardRow[]) {
  return renderWithProviders(
    <AttributesCard
      rows={rows}
      emptyText={NOT_SET}
      stored={{}}
      onCommit={() => {}}
      editorFor={(row) => <p>{`Editing ${row.label}`}</p>}
    />,
    { density: WIDE.density },
  )
}

it('opens a popover on a wide frame', async () => {
  await page.viewport(WIDE.width, WIDE.height)
  renderCard([{ id: 'where', label: 'Location', text: null }])
  await page.getByRole('button', { name: `Location, ${NOT_SET}` }).click()
  await expect.element(page.getByRole('dialog', { name: 'Location' })).toBeVisible()
  await expect.element(page.getByRole('button', { name: DONE })).not.toBeInTheDocument()
})

it('shows the empty text for a row with no value', async () => {
  renderCard([{ id: 'where', label: 'Location', text: null }])
  await expect.element(page.getByText(NOT_SET)).toBeVisible()
})

it.each([
  {
    case: 'names',
    names: ['Bruce Molsky', 'Rayna Gellert'],
    name: 'Players, Bruce Molsky, Rayna Gellert',
  },
  { case: 'no names', names: [], name: `Players, ${NOT_SET}` },
])('names a row of $case by its label and its names', async ({ names, name }) => {
  renderCard([{ id: 'players', label: 'Players', text: null, names }])
  await expect.element(page.getByRole('button', { name })).toBeVisible()
  for (const each of names) await expect.element(page.getByText(each)).toBeVisible()
})

it('keeps a name wider than the row inside the row', async () => {
  await page.viewport(390, 844)
  const long = 'Bartholomew Montgomery-Fitzgerald of the Old Western Mountains and Hollows'
  renderCard([{ id: 'players', label: 'Players', text: null, names: [long] }])
  const row = page.getByRole('button', { name: `Players, ${long}` })
  await expect.element(row).toBeVisible()
  const name = row.getByText(long).element().getBoundingClientRect()
  expect(name.right).toBeLessThanOrEqual(row.element().getBoundingClientRect().right)
})

const SOURCE_ROW = { id: 'source', label: 'Source', text: 'Slippery-Hill' }
const OPEN_SOURCE = 'Open Slippery-Hill'

it("opens a row's web link in a new tab from its own button, not the row", async () => {
  const open = vi.spyOn(window, 'open').mockReturnValue(null)
  renderCard([{ ...SOURCE_ROW, link: { url: 'https://example.com/tune', label: OPEN_SOURCE } }])
  await userEvent.click(page.getByRole('button', { name: OPEN_SOURCE }))
  expect(open).toHaveBeenCalledWith('https://example.com/tune', '_blank', 'noopener,noreferrer')
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  open.mockRestore()
})

it.each([
  { case: 'a script', url: 'javascript:alert(1)' },
  { case: 'text with no scheme', url: 'example.com/tune' },
])('shows no link button for $case', async ({ url }) => {
  renderCard([{ ...SOURCE_ROW, link: { url, label: OPEN_SOURCE } }])
  await expect.element(page.getByRole('button', { name: 'Source, Slippery-Hill' })).toBeVisible()
  await expect.element(page.getByRole('button', { name: OPEN_SOURCE })).not.toBeInTheDocument()
})

/** Saves at once. */
function SaveBody() {
  const edit = useAttributeEdit<{ value: number }>()
  return (
    <button type="button" onClick={() => edit.done({ value: 1 })}>
      Save now
    </button>
  )
}

/** A card whose every save is refused. */
function RefusingCard() {
  const [error, setError] = useState<string | null>(null)
  return (
    <AttributesCard
      rows={[{ id: 'a', label: 'Alpha', text: null }]}
      emptyText={NOT_SET}
      stored={{ value: 0 }}
      onCommit={() => setError('Refused')}
      editorFor={() => <SaveBody />}
      error={error}
    />
  )
}

it('shows why a save from a row was refused', async () => {
  await page.viewport(WIDE.width, WIDE.height)
  renderWithProviders(<RefusingCard />, { density: WIDE.density })
  await page.getByRole('button', { name: `Alpha, ${NOT_SET}` }).click()
  await userEvent.click(page.getByRole('button', { name: 'Save now' }))
  await expect.element(page.getByText('Refused')).toBeVisible()
})

it('slides an editor sheet up from the window foot and back down on Done on touch', async () => {
  const label = 'Name'
  await page.viewport(390, 844)
  holdMotionClock()
  renderWithProviders(
    <AttributesCard
      rows={[{ id: 'name', label, text: null }]}
      emptyText={NOT_SET}
      stored={{}}
      onCommit={() => {}}
      editorFor={(row) => <p>{`Editing ${row.label}`}</p>}
    />,
    { density: 'touch' },
  )
  await page.getByRole('button', { name: `${label}, ${NOT_SET}` }).click()
  const sheet = page.getByRole('dialog', { name: label })
  await expect.element(sheet).toBeInTheDocument()
  const top = () => sheet.element().getBoundingClientRect().top
  const partTop = window.innerHeight * (1 - SHEET.partRatio)
  await expect.poll(top).toBeGreaterThanOrEqual(window.innerHeight - 1)
  motionFrames(1000)
  await expect.poll(top).toBe(partTop)
  await sheet.getByRole('button', { name: DONE }).click()
  motionFrames(50)
  // Still in the page partway down, rather than removed the moment it closed.
  expect(sheet.query()).not.toBeNull()
  expect(top()).toBeGreaterThan(partTop)
  expect(top()).toBeLessThan(window.innerHeight)
  motionFrames(1000)
  await expect.element(sheet).not.toBeInTheDocument()
})
