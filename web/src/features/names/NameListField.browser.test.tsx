import { useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { afterAll, beforeEach, expect, it, vi } from 'vitest'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { pressPage } from '../../test/pressPage'
import { renderWithProviders } from '../../test/render'
import { recordingRow, tuneRow } from '../../test/rows'
import { useAttributeEdit } from '../../ui/attributes/AttributeEditor'
import { AttributesCard } from '../../ui/attributes/AttributesCard'
import { CANCEL } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { TRADITIONAL } from '../tune/detailFields'
import { NameListField, type NameRenamed } from './NameListField'
import {
  ALL_NAMES,
  CHANGE_EVERYWHERE,
  CHANGE_HERE_ONLY,
  EVERYWHERE_NOTE,
  MATCHES,
  NAME_LABEL,
  NO_NAMES,
  USED_BEFORE,
  addName,
  nameRemoved,
  nameSelected,
  mergeNote,
  removeName,
  renameTitle,
  showAllNames,
  usedOn,
} from './namesCopy'

const LABEL = 'Players'

let db: CrosstuneDb

afterAll(async () => {
  await page.viewport(390, 844)
})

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

interface FieldOptions {
  onRenamed?: (rename: NameRenamed) => void
  alwaysSuggest?: readonly string[]
  onDraft?: (names: string[]) => void
}

function Field({ initial, ...options }: FieldOptions & { initial: string[] }) {
  const [names, setNames] = useState(initial)
  return (
    <DbContext.Provider value={db}>
      <NameListField label={LABEL} names={names} onChange={setNames} {...options} />
    </DbContext.Provider>
  )
}

function renderField(initial: string[] = [], options: FieldOptions = {}) {
  return renderWithProviders(<Field initial={initial} {...options} />)
}

const status = (text: string) => page.getByRole('status').filter({ hasText: text })
const input = () => page.getByRole('textbox', { name: NAME_LABEL })
const capsule = (name: string) => page.getByRole('group', { name, exact: true })
const capsuleNames = () =>
  page
    .getByRole('group', { name: LABEL })
    .getByRole('group')
    .elements()
    .map((element) => element.getAttribute('aria-label'))
/** The suggestions under a title, which the list names with the field's label first. */
const suggestions = (title: string) => page.getByRole('listbox', { name: `${LABEL}, ${title}` })
const optionNames = (list: string) =>
  suggestions(list)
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

const LONG_NAME = 'a'.repeat(201)

it.each([
  { case: 'every name', text: 'Bruce Molsky, Rayna Gellert', left: '' },
  {
    case: 'every name but one too long',
    text: `Bruce Molsky, ${LONG_NAME}, Rayna Gellert`,
    left: LONG_NAME,
  },
])('adds $case in pasted text that holds a comma', async ({ text, left }) => {
  renderField()
  await userEvent.click(input())
  paste(text)
  await expect.poll(capsuleNames).toEqual(['Bruce Molsky', 'Rayna Gellert'])
  await expect.element(input()).toHaveValue(left)
})

it('stops taking names at the most a list can hold, keeping focus, until one is removed', async () => {
  renderField(Array.from({ length: 49 }, (_, i) => `Player ${i}`))
  await userEvent.click(input())
  await userEvent.keyboard('Player 49{Enter}')
  await expect.poll(() => capsuleNames().length).toBe(50)
  await expect.element(input()).toHaveFocus()
  await expect.element(input()).toHaveAttribute('readonly')
  await userEvent.keyboard('Player 50{Enter}')
  expect(capsuleNames()).toHaveLength(50)
  await expect.element(input()).toHaveValue('')
  await userEvent.click(page.getByRole('button', { name: removeName('Player 0') }))
  await expect.element(input()).not.toHaveAttribute('readonly')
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
  await expect.element(status(nameSelected('Rayna Gellert'))).toBeInTheDocument()
  expect(capsuleNames()).toEqual(['Bruce Molsky', 'Rayna Gellert'])
  await userEvent.keyboard('{Backspace}')
  await expect.poll(capsuleNames).toEqual(['Bruce Molsky'])
  await expect.element(status(nameRemoved('Rayna Gellert'))).toBeInTheDocument()
})

it('says the list holds no names until one is added', async () => {
  renderField()
  await expect.element(page.getByText(NO_NAMES)).toBeVisible()
  await userEvent.click(input())
  await userEvent.keyboard('Bruce Molsky{Enter}')
  await expect.poll(capsuleNames).toEqual(['Bruce Molsky'])
  await expect.element(page.getByText(NO_NAMES)).not.toBeInTheDocument()
})

it.each([
  {
    case: 'with the typed text as a new name',
    initial: [],
    typed: 'Ed Haley',
    draft: ['Ed Haley'],
  },
  {
    case: 'without typed text the list already holds',
    initial: ['Bruce Molsky'],
    typed: 'bruce molsky',
    draft: ['Bruce Molsky'],
  },
])('reports the names closing now would keep, $case', async ({ initial, typed, draft }) => {
  const onDraft = vi.fn<(names: string[]) => void>()
  renderField(initial, { onDraft })
  await userEvent.click(input())
  await userEvent.keyboard(typed)
  await expect.poll(() => onDraft.mock.lastCall?.[0]).toEqual(draft)
  expect(capsuleNames()).toEqual(initial)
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
  // Show All's own row leaves the list, and focus stays on a row of the list that replaces it.
  await expect
    .poll(() => suggestions(ALL_NAMES).element().contains(document.activeElement))
    .toBe(true)
})

it.each([
  {
    case: 'last among the names used last, when no stored name is it',
    stored: [
      'Alice Gerrard',
      'Bruce Molsky',
      'Clyde Davenport',
      'Ed Haley',
      'Henry Reed',
      'Melvin Wine',
    ],
    initial: [],
    typed: '',
    title: USED_BEFORE,
    offered: [
      'Melvin Wine',
      'Henry Reed',
      'Ed Haley',
      'Clyde Davenport',
      'Bruce Molsky',
      TRADITIONAL,
      showAllNames(7),
    ],
  },
  {
    case: 'once, as stored, when a stored name folds to it',
    stored: ['traditional', 'Ed Haley'],
    initial: [],
    typed: '',
    title: USED_BEFORE,
    offered: ['Ed Haley', 'traditional'],
  },
  {
    case: 'among the matches for the start of a word',
    stored: ['Ed Haley', 'Trad Jazz Band'],
    initial: [],
    typed: 'trad',
    title: MATCHES,
    offered: [addName('trad'), 'Trad Jazz Band', TRADITIONAL],
  },
  {
    case: 'never, while the field holds it',
    stored: ['Ed Haley'],
    initial: [TRADITIONAL],
    typed: '',
    title: USED_BEFORE,
    offered: ['Ed Haley'],
  },
])(
  'offers a name the field always suggests $case',
  async ({ stored, initial, typed, title, offered }) => {
    await seedNames(stored)
    renderField(initial, { alwaysSuggest: [TRADITIONAL] })
    await userEvent.click(input())
    if (typed !== '') await userEvent.keyboard(typed)
    await expect.poll(() => optionNames(title)).toEqual(offered)
  },
)

it('offers the names used last again once typed text is cleared after Show All', async () => {
  await seedNames([
    'Alice Gerrard',
    'Bruce Molsky',
    'Clyde Davenport',
    'Ed Haley',
    'Henry Reed',
    'Melvin Wine',
  ])
  renderField()
  await userEvent.click(page.getByRole('option', { name: showAllNames(6) }))
  await expect.element(suggestions(ALL_NAMES)).toBeVisible()
  await userEvent.click(input())
  await userEvent.keyboard('a{Backspace}')
  await expect.element(suggestions(USED_BEFORE)).toBeVisible()
})

it('adds typed text as focus leaves the field, but not when a suggestion takes the press', async () => {
  await seedNames(['Tommy Jarrell'])
  renderField()
  await userEvent.click(input())
  await userEvent.keyboard('jar')
  await userEvent.click(page.getByRole('option', { name: 'Tommy Jarrell' }))
  await expect.poll(capsuleNames).toEqual(['Tommy Jarrell'])
  await userEvent.click(input())
  await userEvent.keyboard('Ed Haley')
  await pressPage({ position: { x: 5, y: 5 } })
  await expect.poll(capsuleNames).toEqual(['Tommy Jarrell', 'Ed Haley'])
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
  renderField(['Bruce Molsky', 'Rayna Gellert'], { onRenamed })
  await userEvent.click(page.getByRole('button', { name: 'Bruce Molsky', exact: true }))
  await userEvent.fill(
    page.getByRole('dialog').getByRole('textbox', { name: NAME_LABEL }),
    'Bruce Molskey',
  )
  await userEvent.click(page.getByRole('button', { name: CHANGE_HERE_ONLY }))
  await expect.poll(capsuleNames).toEqual(['Bruce Molskey', 'Rayna Gellert'])
  await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  expect(onRenamed).toHaveBeenCalledWith({
    scope: 'here',
    from: 'Bruce Molsky',
    to: 'Bruce Molskey',
  })
  expect((await db.recordings.get('r-0'))?.player_names).toEqual(['Bruce Molsky'])
})

it('changes the name everywhere it is stored, and in this field', async () => {
  await seedNames(['Bruce Molsky'])
  const onRenamed = vi.fn()
  renderField(['Bruce Molsky'], { onRenamed })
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
  expect(onRenamed).toHaveBeenCalledWith({
    scope: 'everywhere',
    from: 'Bruce Molsky',
    to: 'Bruce Molskey',
  })
})

it('leaves the name as it was on Cancel', async () => {
  const onRenamed = vi.fn()
  renderField(['Bruce Molsky'], { onRenamed })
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

const WIDE = { width: 1280, height: 800 }
const STORED: { names: string[] } = { names: [] }

/** The field as the Players row's editor, which saves the draft as it closes. */
function EditorBody() {
  const edit = useAttributeEdit<{ names: string[] }>()
  const [names, setNames] = useState<string[]>([])
  return (
    <NameListField
      label={LABEL}
      names={names}
      onChange={(next) => {
        setNames(next)
        edit.onDraft({ names: next })
      }}
    />
  )
}

it.each([
  {
    case: 'saves typed text when the editor closes',
    close: () => pressPage({ position: { x: 1200, y: 700 } }),
    saved: [[{ names: ['Ed Haley'] }]],
  },
  { case: 'discards typed text on Escape', close: () => userEvent.keyboard('{Escape}'), saved: [] },
])('$case', async ({ close, saved }) => {
  await page.viewport(WIDE.width, WIDE.height)
  const onCommit = vi.fn()
  renderWithProviders(
    <DbContext.Provider value={db}>
      <AttributesCard
        rows={[{ id: 'players', label: LABEL, text: null, names: [] }]}
        emptyText={NOT_SET}
        stored={STORED}
        onCommit={onCommit}
        editorFor={() => <EditorBody />}
      />
    </DbContext.Provider>,
  )
  await page.getByRole('button', { name: `${LABEL}, ${NOT_SET}` }).click()
  await expect.element(input()).toHaveFocus()
  await userEvent.keyboard('Ed Haley')
  await close()
  await expect.element(page.getByRole('dialog', { name: LABEL })).not.toBeInTheDocument()
  await expect.poll(() => onCommit.mock.calls).toEqual(saved)
})
