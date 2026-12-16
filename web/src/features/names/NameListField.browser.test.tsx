import { useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { beforeEach, expect, it, vi } from 'vitest'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { renderWithProviders } from '../../test/render'
import { recordingRow, tuneRow } from '../../test/rows'
import { CANCEL } from '../../ui/confirmCopy'
import { NameListField } from './NameListField'
import {
  ALL_NAMES,
  CHANGE_EVERYWHERE,
  CHANGE_HERE_ONLY,
  EVERYWHERE_NOTE,
  MATCHES,
  NAME_LABEL,
  USED_BEFORE,
  addName,
  mergeNote,
  removeName,
  renameTitle,
  showAllNames,
  usedOn,
} from './namesCopy'

const LABEL = 'Players'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

/** Stores one recording per name, the later names used more recently. */
async function seedNames(names: string[]) {
  await db.recordings.bulkPut(
    names.map((name, i) =>
      recordingRow(`r-${i}`, {
        player_names: [name],
        updated_at: `2026-01-${String(i + 1).padStart(2, '0')}T00:00:00.000Z`,
      }),
    ),
  )
}

function Field({
  initial,
  onRenamed,
}: {
  initial: string[]
  onRenamed?: (scope: 'here' | 'everywhere') => void
}) {
  const [names, setNames] = useState(initial)
  return (
    <DbContext.Provider value={db}>
      <NameListField label={LABEL} names={names} onChange={setNames} onRenamed={onRenamed} />
    </DbContext.Provider>
  )
}

function renderField(initial: string[] = [], onRenamed?: (scope: 'here' | 'everywhere') => void) {
  return renderWithProviders(<Field initial={initial} onRenamed={onRenamed} />)
}

const input = () => page.getByRole('textbox', { name: NAME_LABEL })
const capsule = (name: string) => page.getByRole('group', { name, exact: true })
const capsuleNames = () =>
  page
    .getByRole('group', { name: LABEL })
    .getByRole('group')
    .elements()
    .map((element) => element.getAttribute('aria-label'))
const optionNames = (list: string) =>
  page
    .getByRole('listbox', { name: list })
    .getByRole('option')
    .elements()
    .map((element) => element.getAttribute('aria-label'))

function paste(text: string) {
  const data = new DataTransfer()
  data.setData('text/plain', text)
  input()
    .element()
    .dispatchEvent(
      new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }),
    )
}

it.each([
  { case: 'Return', type: 'Bruce Molsky{Enter}', added: ['Bruce Molsky'] },
  { case: 'a comma', type: 'Ed Haley,', added: ['Ed Haley'] },
  {
    case: 'Return on a joined name, kept whole',
    type: 'Simon and Garfunkel{Enter}',
    added: ['Simon and Garfunkel'],
  },
])('adds what was typed on $case', async ({ type, added }) => {
  renderField()
  await userEvent.click(input())
  await userEvent.keyboard(type)
  await expect.poll(capsuleNames).toEqual(added)
  await expect.element(input()).toHaveValue('')
})

it('adds each name in pasted text that holds a comma', async () => {
  renderField()
  await userEvent.click(input())
  paste('Bruce Molsky, Rayna Gellert')
  await expect.poll(capsuleNames).toEqual(['Bruce Molsky', 'Rayna Gellert'])
  await expect.element(input()).toHaveValue('')
})

it('never adds a name the list already holds', async () => {
  renderField(['Bruce Molsky'])
  await userEvent.click(input())
  await userEvent.keyboard('bruce molsky{Enter}')
  await expect.element(input()).toHaveValue('')
  expect(capsuleNames()).toEqual(['Bruce Molsky'])
})

it('selects the last name on Backspace in the empty field and removes it on a second', async () => {
  renderField(['Bruce Molsky', 'Rayna Gellert'])
  await userEvent.click(input())
  await userEvent.keyboard('{Backspace}')
  await expect.element(capsule('Rayna Gellert')).toHaveAttribute('aria-current', 'true')
  expect(capsuleNames()).toEqual(['Bruce Molsky', 'Rayna Gellert'])
  await userEvent.keyboard('{Backspace}')
  await expect.poll(capsuleNames).toEqual(['Bruce Molsky'])
})

it('removes a name with its remove button', async () => {
  renderField(['Bruce Molsky', 'Rayna Gellert'])
  await userEvent.click(page.getByRole('button', { name: removeName('Bruce Molsky') }))
  await expect.poll(capsuleNames).toEqual(['Rayna Gellert'])
})

it('offers the five names used last, leaving out those in the field, then every name A to Z', async () => {
  const used = [
    'Alice Gerrard',
    'Bruce Molsky',
    'Clyde Davenport',
    'Ed Haley',
    'Henry Reed',
    'Melvin Wine',
    'Tommy Jarrell',
  ]
  await seedNames(used)
  renderField(['Tommy Jarrell'])
  await userEvent.click(input())
  await expect
    .poll(() => optionNames(USED_BEFORE))
    .toEqual([
      'Melvin Wine',
      'Henry Reed',
      'Ed Haley',
      'Clyde Davenport',
      'Bruce Molsky',
      showAllNames(6),
    ])
  await userEvent.click(page.getByRole('option', { name: showAllNames(6) }))
  await expect.poll(() => optionNames(ALL_NAMES)).toEqual(used.slice(0, 6))
})

it('adds a suggestion when it is picked', async () => {
  await seedNames(['Henry Reed'])
  renderField()
  await userEvent.click(page.getByRole('option', { name: 'Henry Reed' }))
  await expect.poll(capsuleNames).toEqual(['Henry Reed'])
})

it('matches the start of any word as the person types', async () => {
  await seedNames(['Tommy Jarrell', 'Benjamin Franklin'])
  renderField()
  await userEvent.click(input())
  await userEvent.keyboard('jar')
  await expect.poll(() => optionNames(MATCHES)).toEqual([addName('jar'), 'Tommy Jarrell'])
})

it('offers no new name for text that is already a name', async () => {
  await seedNames(['Tommy Jarrell'])
  renderField()
  await userEvent.click(input())
  await userEvent.keyboard('tommy jarrell')
  await expect.poll(() => optionNames(MATCHES)).toEqual(['Tommy Jarrell'])
})

it('opens a rename for a name, with where it is used', async () => {
  await seedNames(['Bruce Molsky'])
  await db.tunes.put(tuneRow('t-1', "Soldier's Joy", { composer_names: ['Bruce Molsky'] }))
  renderField(['Bruce Molsky'])
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  const dialog = page.getByRole('dialog', { name: renameTitle('Bruce Molsky') })
  await expect.element(dialog).toBeVisible()
  await expect.element(dialog.getByText(`${usedOn(1, 1)} ${EVERYWHERE_NOTE}`)).toBeVisible()
  await expect
    .element(dialog.getByRole('textbox', { name: NAME_LABEL }))
    .toHaveValue('Bruce Molsky')
})

it('says a rename into another name merges the two', async () => {
  await seedNames(['Bruce Molsky', 'Rayna Gellert'])
  renderField(['Bruce Molsky'])
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(
    page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }),
    'rayna gellert',
  )
  await expect
    .element(page.getByText(`${usedOn(1, 0)} ${mergeNote('Rayna Gellert')}`))
    .toBeVisible()
})

it.each([
  { case: 'blank', text: '  ' },
  { case: 'two names', text: 'Bruce, Rayna' },
])('turns both changes off for a new name that is $case', async ({ text }) => {
  renderField(['Bruce Molsky'])
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }), text)
  await expect.element(page.getByRole('button', { name: CHANGE_EVERYWHERE })).toBeDisabled()
  await expect.element(page.getByRole('button', { name: CHANGE_HERE_ONLY })).toBeDisabled()
})

it('changes the name in this field only', async () => {
  await seedNames(['Bruce Molsky'])
  const onRenamed = vi.fn()
  renderField(['Bruce Molsky', 'Rayna Gellert'], onRenamed)
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(
    page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }),
    'Bruce Molskey',
  )
  await userEvent.click(page.getByRole('button', { name: CHANGE_HERE_ONLY }))
  await expect.poll(capsuleNames).toEqual(['Bruce Molskey', 'Rayna Gellert'])
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  expect(onRenamed).toHaveBeenCalledWith('here')
  expect((await db.recordings.get('r-0'))?.player_names).toEqual(['Bruce Molsky'])
})

it('changes the name everywhere it is stored, and in this field', async () => {
  await seedNames(['Bruce Molsky'])
  const onRenamed = vi.fn()
  renderField(['Bruce Molsky'], onRenamed)
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(
    page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }),
    'Bruce Molskey',
  )
  await userEvent.click(page.getByRole('button', { name: CHANGE_EVERYWHERE }))
  await expect.poll(capsuleNames).toEqual(['Bruce Molskey'])
  await expect
    .poll(async () => (await db.recordings.get('r-0'))?.player_names)
    .toEqual(['Bruce Molskey'])
  expect(onRenamed).toHaveBeenCalledWith('everywhere')
})

it('leaves the name as it was on Cancel', async () => {
  const onRenamed = vi.fn()
  renderField(['Bruce Molsky'], onRenamed)
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(
    page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }),
    'Bruce Molskey',
  )
  await userEvent.click(page.getByRole('button', { name: CANCEL }))
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  expect(capsuleNames()).toEqual(['Bruce Molsky'])
  expect(onRenamed).not.toHaveBeenCalled()
})
