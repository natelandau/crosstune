import { MemoryRouter } from 'react-router'
import { page, userEvent } from 'vitest/browser'
import { afterAll, expect, it, vi } from 'vitest'
import { addToList, createList } from '../../commands/lists'
import * as tunes from '../../commands/tunes'
import { createTune } from '../../commands/tunes'
import type { Instrument } from '../../api/vocabulary'
import type { LocalTune } from '../../db/types'
import { INSTRUMENT_LABELS, STATUS_LABELS, TUNINGS } from '../../constants'
import { capoLabel, tuningLabel } from '../../domain/instruments'
import { openTestDb } from '../../test/db'
import { pressPage } from '../../test/pressPage'
import { dataProviders } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import { DONE } from '../../ui/confirmCopy'
import { KEY, spokenKey } from '../../ui/keyName'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { DETAIL_LABELS, PART_MODE_LABELS } from './detailFields'
import { STATUS_HEADER } from './tuneFormCopy'
import {
  ADD_DETAIL,
  attributeRowName,
  CAPO_MENU,
  DETAILS_SECTION,
  NONE_CHOICE,
  OTHER_GENRE,
  OTHER_PARTS,
  OTHER_TUNING,
  OTHER_TYPE,
  PROPERTY_BUTTONS_LABEL,
} from './attributeCopy'
import { TuneDetails } from './TuneDetails'
import { TuneLists } from './TuneLists'
import { TunePropertyButtons } from './TunePropertyButtons'
import { useAttributeWrite } from './useAttributeWrite'
import { useTune } from './useTune'
import { typeDate } from '../../test/dateField'
import { NAME_LABEL, removeName } from '../names/namesCopy'

// A passthrough a test can refuse once; every other test runs the real command.
vi.mock('../../commands/tunes', async (original) => {
  const actual = await original<typeof tunes>()
  return { ...actual, updateTuneEntry: vi.fn(actual.updateTuneEntry) }
})

afterAll(async () => {
  await page.viewport(390, 844)
})

function Page({ tuneId, instruments }: { tuneId: string; instruments: ReadonlySet<Instrument> }) {
  const view = useTune(tuneId)
  const write = useAttributeWrite(tuneId)
  if (!view) return null
  return (
    <MemoryRouter>
      <TunePropertyButtons view={view} instruments={instruments} write={write} showsTip={false} />
      <TuneDetails view={view} instruments={instruments} />
    </MemoryRouter>
  )
}

async function setup(
  tune: Parameters<typeof createTune>[1] = { title: 'Reel', composer_names: ['Kenny Baker'] },
  frame: 'wide' | 'phone' = 'wide',
  user: Partial<Parameters<typeof createTune>[2]> = {},
  instruments: Instrument[] = ['violin'],
) {
  if (frame === 'phone') await page.viewport(390, 844)
  else await page.viewport(1280, 800)
  const db = openTestDb()
  const { tuneId } = await createTune(db, tune, {
    learned_from_names: [],
    status: 'learning',
    ...user,
  })
  const Data = dataProviders({ db })
  renderWithProviders(
    <Data>
      <Page tuneId={tuneId} instruments={new Set(instruments)} />
    </Data>,
    { density: frame === 'phone' ? 'touch' : 'pointer' },
  )
  return { db, tuneId }
}

const row = (name: string) => page.getByRole('button', { name })
const buttons = () => page.getByRole('group', { name: PROPERTY_BUTTONS_LABEL })
const details = () => page.getByRole('region', { name: DETAILS_SECTION })
const userTune = async (db: ReturnType<typeof openTestDb>, tuneId: string) =>
  db.user_tunes.where('tune_id').equals(tuneId).first()
// Held as long as a person holds a click, so the page draws frames between press and release.
const dismiss = () => pressPage({ position: { x: 1200, y: 700 }, delay: 100 })
const nameField = () => page.getByRole('textbox', { name: NAME_LABEL })

it('choosing a status in the menu saves it and closes the menu', async () => {
  const { db, tuneId } = await setup()
  await buttons()
    .getByRole('button', { name: attributeRowName(STATUS_HEADER, STATUS_LABELS.learning) })
    .click()
  await page.getByRole('menuitemradio', { name: STATUS_LABELS.known }).click()
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
  await expect.poll(async () => (await userTune(db, tuneId))?.status).toBe('known')
  await expect
    .element(
      buttons().getByRole('button', { name: attributeRowName(STATUS_HEADER, STATUS_LABELS.known) }),
    )
    .toBeVisible()
})

type StoredTune = LocalTune
const tuningOf = (instrument: Instrument) => (tune: StoredTune) =>
  (tune.tunings as Record<string, unknown>)[instrument]
/** An item of the menu opened last, which is the submenu while one shows. */
const menuItem = (name: string) => page.getByRole('menu').last().getByText(name, { exact: true })
const pickAll = async (path: readonly string[]) => {
  for (const name of path)
    await page.getByRole('menu').last().getByText(name, { exact: true }).click()
}

it.each([
  [
    'a tuning',
    { title: 'Reel' },
    'violin',
    attributeRowName(tuningLabel('violin', NO_INSTRUMENTS)),
    [TUNINGS.violin[1]!],
    tuningOf('violin'),
    { tuning: TUNINGS.violin[1] },
  ],
  [
    'None for a tuning',
    { title: 'Reel', tunings: { violin: { tuning: TUNINGS.violin[1]! } } },
    'violin',
    attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), TUNINGS.violin[1]),
    [NONE_CHOICE],
    tuningOf('violin'),
    undefined,
  ],
  [
    'a capo',
    { title: 'Reel' },
    'guitar',
    attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS)),
    [CAPO_MENU, '2'],
    tuningOf('guitar'),
    { capo: 2 },
  ],
  [
    'no capo',
    { title: 'Reel', tunings: { guitar: { tuning: 'DADGAD', capo: 2 } } },
    'guitar',
    attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS), 'DADGAD, capo 2'),
    [CAPO_MENU, NONE_CHOICE],
    tuningOf('guitar'),
    { tuning: 'DADGAD' },
  ],
  [
    'no capo on an instrument that takes none',
    { title: 'Reel', tunings: { violin: { tuning: 'AEAE', capo: 2 } } },
    'violin',
    attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'AEAE, capo 2'),
    [CAPO_MENU, NONE_CHOICE],
    tuningOf('violin'),
    { tuning: 'AEAE' },
  ],
  [
    'a type',
    { title: 'Reel', tune_type: 'Reel' },
    'violin',
    attributeRowName(DETAIL_LABELS.tune_type, 'Reel'),
    ['Jig'],
    (tune: StoredTune) => tune.tune_type,
    'Jig',
  ],
  [
    'None for a type',
    { title: 'Reel', tune_type: 'Jig' },
    'violin',
    attributeRowName(DETAIL_LABELS.tune_type, 'Jig'),
    [NONE_CHOICE],
    (tune: StoredTune) => tune.tune_type,
    null,
  ],
  [
    'a time signature',
    { title: 'Reel', time_signature: '2/4' },
    'violin',
    attributeRowName(DETAIL_LABELS.time_signature, '2/4'),
    ['6/8'],
    (tune: StoredTune) => tune.time_signature,
    '6/8',
  ],
  [
    'None for a time signature',
    { title: 'Reel', time_signature: '2/4' },
    'violin',
    attributeRowName(DETAIL_LABELS.time_signature, '2/4'),
    [NONE_CHOICE],
    (tune: StoredTune) => tune.time_signature,
    null,
  ],
  [
    'a genre',
    { title: 'Reel', genre: 'Old-time' },
    'violin',
    attributeRowName(DETAIL_LABELS.genre, 'Old-time'),
    ['Irish'],
    (tune: StoredTune) => tune.genre,
    'Irish',
  ],
  [
    'None for a genre',
    { title: 'Reel', genre: 'Old-time' },
    'violin',
    attributeRowName(DETAIL_LABELS.genre, 'Old-time'),
    [NONE_CHOICE],
    (tune: StoredTune) => tune.genre,
    null,
  ],
] as const)(
  "saves %s picked from its button's menu and closes the menu",
  async (_, tune, instrument, button, path, read, want) => {
    const { db, tuneId } = await setup(
      { composer_names: [], ...tune } as Parameters<typeof setup>[0],
      'wide',
      {},
      [instrument],
    )
    await buttons().getByRole('button', { name: button }).click()
    await pickAll(path)
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await expect.poll(async () => read((await db.tunes.get(tuneId))!)).toEqual(want)
  },
)

it.each([
  [DETAIL_LABELS.tune_type, { tune_type: 'Jig' }, 'Jig'],
  [DETAIL_LABELS.time_signature, { time_signature: '2/4' }, '2/4'],
  [DETAIL_LABELS.genre, { genre: 'Old-time' }, 'Old-time'],
] as const)(
  'moves focus to Status after None takes the %s button away',
  async (label, tune, value) => {
    await setup({ title: 'Reel', composer_names: [], ...tune })
    const button = buttons().getByRole('button', { name: attributeRowName(label, value) })
    await button.click()
    await pickAll([NONE_CHOICE])
    await expect.element(button).not.toBeInTheDocument()
    await expect
      .element(
        buttons().getByRole('button', {
          name: attributeRowName(STATUS_HEADER, STATUS_LABELS.learning),
        }),
      )
      .toHaveFocus()
  },
)

it.each([
  [
    OTHER_TUNING,
    buttons,
    attributeRowName(tuningLabel('violin', NO_INSTRUMENTS)),
    tuningLabel('violin', NO_INSTRUMENTS),
  ],
  [OTHER_TYPE, buttons, attributeRowName(DETAIL_LABELS.tune_type, 'Reel'), DETAIL_LABELS.tune_type],
  [OTHER_GENRE, buttons, attributeRowName(DETAIL_LABELS.genre, 'Old-time'), DETAIL_LABELS.genre],
  [
    OTHER_PARTS,
    details,
    attributeRowName(DETAIL_LABELS.part_structure, 'AABB'),
    DETAIL_LABELS.part_structure,
  ],
] as const)('%s opens the editor with its text field', async (other, where, opener, field) => {
  await setup({
    composer_names: [],
    title: 'Reel',
    tune_type: 'Reel',
    genre: 'Old-time',
    part_structure: 'AABB',
  })
  await where().getByRole('button', { name: opener }).click()
  await pickAll([other])
  await expect.element(page.getByRole('combobox', { name: field })).toBeVisible()
})

it.each([
  [
    'a set type by its value alone',
    { tune_type: 'Jig' },
    ['violin'],
    [[attributeRowName(DETAIL_LABELS.tune_type, 'Jig'), 'Jig']],
  ],
  [
    'one set tuning by its value alone',
    { tunings: { violin: { tuning: 'GDAE' } } },
    ['violin'],
    [[attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'GDAE'), 'GDAE']],
  ],
  [
    'each set tuning with its instrument when two show',
    { tunings: { violin: { tuning: 'GDAE' }, guitar: { tuning: 'DADGAD' } } },
    ['violin', 'guitar'],
    [
      [
        attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'GDAE'),
        `${INSTRUMENT_LABELS.violin}GDAE`,
      ],
      [
        attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS), 'DADGAD'),
        `${INSTRUMENT_LABELS.guitar}DADGAD`,
      ],
    ],
  ],
  [
    'a set tuning with its instrument beside an empty one, which names its tuning',
    { tunings: { violin: { tuning: 'GDAE' } } },
    ['violin', 'guitar'],
    [
      [
        attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'GDAE'),
        `${INSTRUMENT_LABELS.violin}GDAE`,
      ],
      [
        attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS)),
        tuningLabel('guitar', NO_INSTRUMENTS),
      ],
    ],
  ],
] as const)('shows %s', async (_, tune, instruments, want) => {
  await setup({ title: 'Reel', composer_names: [], ...tune }, 'wide', {}, [...instruments])
  for (const [name, text] of want)
    await expect
      .poll(() => buttons().getByRole('button', { name }).element().textContent)
      .toBe(text)
})

it('offers only None for a capo stored on an instrument that takes none', async () => {
  await setup({
    composer_names: [],
    title: 'Reel',
    tunings: { violin: { tuning: 'AEAE', capo: 2 } },
  })
  await buttons()
    .getByRole('button', {
      name: attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'AEAE, capo 2'),
    })
    .click()
  await pickAll([CAPO_MENU])
  await expect
    .poll(() =>
      page
        .getByRole('menu')
        .last()
        .getByRole('menuitemradio')
        .elements()
        .map((item) => item.textContent),
    )
    .toEqual([NONE_CHOICE])
})

it('checks no tuning when the stored one is not in the list', async () => {
  await setup({ composer_names: [], title: 'Reel', tunings: { violin: { tuning: 'AEAC' } } })
  await buttons()
    .getByRole('button', { name: attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'AEAC') })
    .click()
  await expect.element(menuItem(TUNINGS.violin[0]!)).toBeVisible()
  const checked = page.getByRole('menu').element().querySelectorAll('[aria-checked="true"]')
  expect(checked).toHaveLength(0)
})

it("lists every set field in Details, a menu field's row opening its menu", async () => {
  const { db, tuneId } = await setup(
    {
      title: 'Reel',
      tune_type: 'Jig',
      part_structure: 'AABB',
      is_crooked: true,
      key: 'D',
      modes: ['major', 'minor'],
      alternate_titles: ['Love Somebody'],
      time_signature: '2/4',
      genre: 'Old-time',
      composer_names: ['Kenny Baker'],
      tunings: { guitar: { tuning: 'DADGAD', capo: 2 } },
    },
    'wide',
    {},
    ['guitar'],
  )
  await expect
    .poll(() =>
      details()
        .getByRole('button')
        .elements()
        .map((button) => button.getAttribute('aria-label')),
    )
    .toEqual([
      attributeRowName(STATUS_HEADER, STATUS_LABELS.learning),
      attributeRowName(DETAIL_LABELS.tune_type, 'Jig'),
      attributeRowName(DETAIL_LABELS.part_structure, 'AABB'),
      attributeRowName(DETAIL_LABELS.is_crooked, DETAIL_LABELS.is_crooked),
      attributeRowName(KEY, 'D major'),
      attributeRowName(DETAIL_LABELS.alternate_titles, 'Love Somebody'),
      attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS), 'DADGAD'),
      attributeRowName(capoLabel('guitar', NO_INSTRUMENTS), '2'),
      attributeRowName(DETAIL_LABELS.time_signature, '2/4'),
      attributeRowName(PART_MODE_LABELS[1], 'minor'),
      attributeRowName(DETAIL_LABELS.genre, 'Old-time'),
      attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker'),
      null,
    ])
  await details()
    .getByRole('button', { name: attributeRowName(capoLabel('guitar', NO_INSTRUMENTS), '2') })
    .click()
  await expect.element(menuItem(OTHER_TUNING)).toBeVisible()
  await pickAll([CAPO_MENU, '3'])
  await expect
    .poll(async () => tuningOf('guitar')((await db.tunes.get(tuneId))!))
    .toEqual({ tuning: 'DADGAD', capo: 3 })
  await details()
    .getByRole('button', { name: attributeRowName(DETAIL_LABELS.part_structure, 'AABB') })
    .click()
  await expect.element(menuItem(OTHER_PARTS)).toBeVisible()
  await pickAll(['AB'])
  await expect.poll(async () => (await db.tunes.get(tuneId))?.part_structure).toBe('AB')
  await details()
    .getByRole('button', {
      name: attributeRowName(DETAIL_LABELS.is_crooked, DETAIL_LABELS.is_crooked),
    })
    .click()
  await pickAll([DETAIL_LABELS.is_crooked])
  await expect.poll(async () => (await db.tunes.get(tuneId))?.is_crooked).toBe(false)
})

it('Add Detail… opens a menu of only the empty fields, and an item opens its editor', async () => {
  await setup({ title: 'Reel', genre: 'Old-time', composer_names: ['Kenny Baker'] }, 'wide', {}, [
    'violin',
    'guitar',
  ])
  await row(ADD_DETAIL).click()
  const menu = page.getByRole('menu')
  await expect
    .poll(() =>
      menu
        .getByRole('menuitem')
        .elements()
        .map((item) => item.textContent),
    )
    .toEqual([
      DETAIL_LABELS.tune_type,
      DETAIL_LABELS.part_structure,
      DETAIL_LABELS.is_crooked,
      KEY,
      DETAIL_LABELS.alternate_titles,
      tuningLabel('violin', NO_INSTRUMENTS),
      tuningLabel('guitar', NO_INSTRUMENTS),
      DETAIL_LABELS.time_signature,
      DETAIL_LABELS.learned_from,
      DETAIL_LABELS.learned_on,
    ])
  await menu.getByRole('menuitem', { name: DETAIL_LABELS.learned_from }).click()
  await expect.element(page.getByRole('dialog', { name: DETAIL_LABELS.learned_from })).toBeVisible()
})

it.each([
  [
    'a type',
    DETAIL_LABELS.tune_type,
    () => page.getByRole('combobox', { name: DETAIL_LABELS.tune_type }),
  ],
  [
    'parts',
    DETAIL_LABELS.part_structure,
    () => page.getByRole('combobox', { name: DETAIL_LABELS.part_structure }),
  ],
  ['a key', KEY, () => page.getByRole('option', { name: spokenKey('A'), exact: true })],
  [
    'alternate titles',
    DETAIL_LABELS.alternate_titles,
    () => page.getByRole('textbox', { name: DETAIL_LABELS.alternate_titles }),
  ],
  [
    'a tuning',
    tuningLabel('violin', NO_INSTRUMENTS),
    () => page.getByRole('combobox', { name: tuningLabel('violin', NO_INSTRUMENTS) }),
  ],
] as const)('Add Detail… opens the editor for %s', async (_, item, field) => {
  await setup({ composer_names: [], title: 'Reel' })
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: item }).click()
  await expect.element(page.getByRole('dialog', { name: item })).toBeVisible()
  await expect.element(field()).toBeVisible()
})

it('turns crooked on from Add Detail… and focuses its new row', async () => {
  const { db, tuneId } = await setup({ composer_names: [], title: 'Reel' })
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: DETAIL_LABELS.is_crooked }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.is_crooked).toBe(true)
  await expect
    .element(row(attributeRowName(DETAIL_LABELS.is_crooked, DETAIL_LABELS.is_crooked)))
    .toHaveFocus()
})

it('adds a key from Add Detail… and focuses its new row', async () => {
  const { db, tuneId } = await setup({ composer_names: [], title: 'Reel' })
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: KEY }).click()
  await page.getByRole('option', { name: spokenKey('A'), exact: true }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.key).toBe('A')
  await dismiss()
  await expect.element(row(attributeRowName(KEY, 'A'))).toHaveFocus()
})

it('keeps the editor open after a pick fills the last empty detail from Add Detail…', async () => {
  const { db, tuneId } = await setup(
    {
      title: 'Reel',
      tune_type: 'Reel',
      part_structure: 'AABB',
      is_crooked: true,
      key: 'D',
      modes: ['major', 'minor', 'dorian', 'mixolydian'],
      alternate_titles: ['Love Somebody'],
      time_signature: '2/4',
      genre: 'Old-time',
      composer_names: ['Kenny Baker'],
    },
    'wide',
    { learned_from_names: ['Henry Reed'], learned_on: '2024-03-05' },
    ['guitar'],
  )
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).click()
  await page.getByRole('combobox', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).fill('DADG')
  await page.getByRole('option', { name: 'DADGAD' }).click()
  await expect
    .poll(async () => tuningOf('guitar')((await db.tunes.get(tuneId))!))
    .toEqual({
      tuning: 'DADGAD',
    })
  // The editor's anchor stays while it shows, though no empty detail is left to add.
  await expect
    .element(
      details().getByRole('button', {
        name: attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS), 'DADGAD'),
      }),
    )
    .toBeVisible()
  expect(row(ADD_DETAIL).query()).not.toBeNull()
  await page.getByRole('button', { name: new RegExp(capoLabel('guitar', NO_INSTRUMENTS)) }).click()
  await page.getByRole('option', { name: '2', exact: true }).click()
  await dismiss()
  await expect
    .poll(async () => tuningOf('guitar')((await db.tunes.get(tuneId))!))
    .toEqual({
      tuning: 'DADGAD',
      capo: 2,
    })
  await expect
    .element(
      details().getByRole('button', {
        name: attributeRowName(tuningLabel('guitar', NO_INSTRUMENTS), 'DADGAD'),
      }),
    )
    .toHaveFocus()
  expect(row(ADD_DETAIL).query()).toBeNull()
})

it('focuses the capo row after Add Detail… saves only a capo', async () => {
  const { db, tuneId } = await setup({ composer_names: [], title: 'Reel' }, 'wide', {}, ['guitar'])
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).click()
  await page.getByRole('button', { name: new RegExp(capoLabel('guitar', NO_INSTRUMENTS)) }).click()
  await page.getByRole('option', { name: '2', exact: true }).click()
  await dismiss()
  await expect
    .poll(async () => tuningOf('guitar')((await db.tunes.get(tuneId))!))
    .toEqual({
      capo: 2,
    })
  await expect
    .element(row(attributeRowName(capoLabel('guitar', NO_INSTRUMENTS), '2')))
    .toHaveFocus()
})

it.each([
  [
    "another instrument's tuning",
    { violin: { tuning: 'GDAE' } },
    attributeRowName(tuningLabel('violin', NO_INSTRUMENTS), 'GDAE'),
    { violin: { tuning: 'GDAE' }, guitar: { tuning: 'DADGAD' } },
  ],
  [
    "the same instrument's capo",
    { guitar: { capo: 3 } },
    attributeRowName(capoLabel('guitar', NO_INSTRUMENTS), '3'),
    { guitar: { tuning: 'DADGAD', capo: 3 } },
  ],
])("keeps %s that arrives while Add Detail…'s editor is open", async (_, synced, shown, want) => {
  const { db, tuneId } = await setup({ composer_names: [], title: 'Reel' }, 'wide', {}, ['guitar'])
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).click()
  await page.getByRole('combobox', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).fill('DADGAD')
  // As a sync from another device would.
  await db.tunes.update(tuneId, { tunings: synced })
  await expect.element(details().getByRole('button', { name: shown })).toBeInTheDocument()
  await userEvent.keyboard('{Enter}')
  await expect.poll(async () => (await db.tunes.get(tuneId))!.tunings).toEqual(want)
})

it("adds the next part's mode from Add Detail… and shows it as a row", async () => {
  const { db, tuneId } = await setup({ composer_names: [], title: 'Reel', modes: ['major'] })
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: PART_MODE_LABELS[1] }).click()
  await page
    .getByRole('dialog', { name: PART_MODE_LABELS[1] })
    .getByRole('button', { name: new RegExp(`${PART_MODE_LABELS[1]}$`) })
    .click()
  await page.getByRole('option', { name: 'minor' }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.modes).toEqual(['major', 'minor'])
  await expect.element(row(attributeRowName(PART_MODE_LABELS[1], 'minor'))).toBeVisible()
})

it.each<[string, Parameters<typeof setup>[0], Parameters<typeof setup>[2]]>([
  ['the first detail', { title: 'Reel', composer_names: [] }, {}],
  [
    'the last empty detail',
    {
      title: 'Reel',
      composer_names: [],
      tune_type: 'Reel',
      part_structure: 'AABB',
      is_crooked: true,
      key: 'D',
      alternate_titles: ['Love Somebody'],
      tunings: { violin: { tuning: 'GDAE' } },
      time_signature: '2/4',
      genre: 'Old-time',
    },
    { learned_from_names: ['Henry Reed'], learned_on: '2024-03-05' },
  ],
])('moves focus to the new row after adding %s', async (_, tune, user) => {
  await setup(tune, 'wide', user)
  await row(ADD_DETAIL).click()
  await page.getByRole('menuitem', { name: DETAIL_LABELS.composer }).click()
  await nameField().fill('Kenny Baker')
  await dismiss()
  await expect.element(row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker'))).toHaveFocus()
})

it('moves focus to Add Detail… after clearing a detail', async () => {
  await setup({ title: 'Reel', composer_names: ['Kenny Baker'], genre: 'Old-time' })
  const composer = row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker'))
  await composer.click()
  await page.getByRole('button', { name: removeName('Kenny Baker') }).click()
  await dismiss()
  await expect.element(composer).not.toBeInTheDocument()
  await expect.element(row(ADD_DETAIL)).toHaveFocus()
})

it('a tune with every detail set offers no Add Detail…', async () => {
  await setup(
    {
      title: 'Reel',
      tune_type: 'Reel',
      part_structure: 'AABB',
      is_crooked: true,
      key: 'D',
      alternate_titles: ['Love Somebody'],
      tunings: { violin: { tuning: 'GDAE' } },
      time_signature: '2/4',
      genre: 'Old-time',
      composer_names: ['Kenny Baker'],
    },
    'wide',
    { learned_from_names: ['Henry Reed'], learned_on: '2024-03-05' },
  )
  await expect.element(page.getByRole('heading', { name: DETAILS_SECTION })).toBeVisible()
  expect(row(ADD_DETAIL).query()).toBeNull()
})

it('says why a write from a row was refused', async () => {
  await setup()
  vi.mocked(tunes.updateTuneEntry).mockRejectedValueOnce(new Error('Could not save'))
  await row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker')).click()
  await nameField().fill('Bill Monroe')
  await dismiss()
  await expect.element(page.getByRole('alert')).toHaveTextContent('Could not save')
})

it.each([
  [
    'Time Signature',
    { title: 'Reel', time_signature: '2/4' },
    attributeRowName(DETAIL_LABELS.time_signature, '2/4'),
    '6/8',
    (tune: StoredTune) => tune.time_signature,
    '6/8',
  ],
  [
    'None for a Time Signature this client does not know',
    { title: 'Reel', time_signature: '5/4' },
    attributeRowName(DETAIL_LABELS.time_signature, '5/4'),
    NONE_CHOICE,
    (tune: StoredTune) => tune.time_signature,
    null,
  ],
  [
    'Genre',
    { title: 'Reel', genre: 'Old-time' },
    attributeRowName(DETAIL_LABELS.genre, 'Old-time'),
    'Irish',
    (tune: StoredTune) => tune.genre,
    'Irish',
  ],
  [
    'B Part Mode',
    { title: 'Reel', modes: ['major', 'minor'] },
    attributeRowName(PART_MODE_LABELS[1], 'minor'),
    'dorian',
    (tune: StoredTune) => tune.modes,
    ['major', 'dorian'],
  ],
  [
    'None for C Part Mode',
    { title: 'Reel', modes: ['major', 'minor', 'dorian'] },
    attributeRowName(PART_MODE_LABELS[2], 'dorian'),
    NONE_CHOICE,
    (tune: StoredTune) => tune.modes,
    ['major', 'minor'],
  ],
] as const)(
  "saves %s on one pick from its Details row's menu",
  async (_, tune, opener, pick, read, want) => {
    const { db, tuneId } = await setup({ composer_names: [], ...tune } as Parameters<
      typeof setup
    >[0])
    await details().getByRole('button', { name: opener }).click()
    await pickAll([pick])
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await expect.poll(async () => read((await db.tunes.get(tuneId))!)).toEqual(want)
  },
)

const LONG_DATE = new Intl.DateTimeFormat(undefined, { dateStyle: 'long', timeZone: 'UTC' })
const learnedOnRow = (text: string) => row(attributeRowName(DETAIL_LABELS.learned_on, text))
const learnedOn = async (db: Awaited<ReturnType<typeof setup>>['db'], tuneId: string) =>
  (await db.user_tunes.where('tune_id').equals(tuneId).first())?.learned_on

it('picks Learned On from the calendar one click opens, saving and closing', async () => {
  const { db, tuneId } = await setup(undefined, 'wide', { learned_on: '2026-09-10' })
  await learnedOnRow('Sep 10, 2026').click()
  const month = page.getByRole('grid', { name: /September 2026/ })
  await expect.element(month).toBeVisible()
  await month
    .getByRole('button', { name: new RegExp(LONG_DATE.format(Date.UTC(2026, 8, 24))) })
    .click()
  await expect
    .element(page.getByRole('dialog', { name: DETAIL_LABELS.learned_on }))
    .not.toBeInTheDocument()
  await expect.poll(() => learnedOn(db, tuneId)).toBe('2026-09-24')
})

it('saves no typed Learned On date on Escape', async () => {
  const { db, tuneId } = await setup(undefined, 'wide', { learned_on: '2026-09-10' })
  await learnedOnRow('Sep 10, 2026').click()
  const editor = page.getByRole('dialog', { name: DETAIL_LABELS.learned_on })
  await expect.element(editor.getByRole('spinbutton').first()).toHaveFocus()
  await typeDate(editor, { year: 2019, month: 3, day: 14 })
  await userEvent.keyboard('{Escape}')
  await expect.element(editor).not.toBeInTheDocument()
  await expect.element(learnedOnRow('Sep 10, 2026')).toHaveFocus()
  expect(await learnedOn(db, tuneId)).toBe('2026-09-10')
})

it('returns focus to the row after Escape', async () => {
  await setup()
  const composer = row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker'))
  await composer.click()
  await nameField().fill('Bill Monroe')
  await userEvent.keyboard('{Escape}')
  await expect.element(composer).toHaveFocus()
})

it('shows each composer and learned from name on its row', async () => {
  await setup({ title: 'Reel', composer_names: ['Ed Haley', 'Kenny Baker'] }, 'wide', {
    learned_from_names: ['Henry Reed'],
  })
  const composer = row(attributeRowName(DETAIL_LABELS.composer, 'Ed Haley, Kenny Baker'))
  await expect.element(composer.getByText('Ed Haley', { exact: true })).toBeVisible()
  await expect.element(composer.getByText('Kenny Baker', { exact: true })).toBeVisible()
  await expect
    .element(
      row(attributeRowName(DETAIL_LABELS.learned_from, 'Henry Reed')).getByText('Henry Reed', {
        exact: true,
      }),
    )
    .toBeVisible()
})

it('adds a typed name and returns focus to the row after a click outside', async () => {
  const { db, tuneId } = await setup()
  await row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker')).click()
  await nameField().fill('Bill Monroe')
  await dismiss()
  await expect
    .element(row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker, Bill Monroe')))
    .toHaveFocus()
  expect((await db.tunes.get(tuneId))?.composer_names).toEqual(['Kenny Baker', 'Bill Monroe'])
})

it('returns focus to the row after Done in the phone sheet', async () => {
  await setup(undefined, 'phone')
  const composer = row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker'))
  await composer.click()
  await page.getByRole('button', { name: DONE }).click()
  await expect.element(composer).toHaveFocus()
})

it('opens one editor at a time', async () => {
  await setup({ title: 'Reel', composer_names: ['Kenny Baker'] }, 'wide', {
    learned_from_names: ['Henry Reed'],
  })
  await row(attributeRowName(DETAIL_LABELS.composer, 'Kenny Baker')).click()
  await expect.element(page.getByRole('dialog', { name: DETAIL_LABELS.composer })).toBeVisible()
  // A press outside the open editor only closes it, so the next row takes a press of its own.
  await dismiss()
  await expect
    .element(page.getByRole('dialog', { name: DETAIL_LABELS.composer }))
    .not.toBeInTheDocument()
  await row(attributeRowName(DETAIL_LABELS.learned_from, 'Henry Reed')).click()
  await expect.element(page.getByRole('dialog', { name: DETAIL_LABELS.learned_from })).toBeVisible()
  expect(page.getByRole('dialog').elements()).toHaveLength(1)
})

it('lists link to the list and add to a list', async () => {
  const onAddToList = vi.fn()
  const db = openTestDb()
  const { userTuneId } = await createTune(
    db,
    { composer_names: [], title: 'Reel' },
    { learned_from_names: [], status: 'learning' },
  )
  const listId = await createList(db, 'Fall practice')
  await addToList(db, listId, userTuneId)
  const Data = dataProviders({ db })
  renderWithProviders(
    <Data>
      <MemoryRouter>
        <TuneLists
          inLists={[{ id: listId, name: 'Fall practice', itemId: 'i' }]}
          onAddToList={onAddToList}
        />
      </MemoryRouter>
    </Data>,
    { density: 'pointer' },
  )
  await expect
    .element(page.getByRole('link', { name: 'Fall practice' }))
    .toHaveAttribute('href', `/lists/${listId}`)
  await page.getByRole('button', { name: ADD_TO_LIST }).click()
  expect(onAddToList).toHaveBeenCalledOnce()
})
