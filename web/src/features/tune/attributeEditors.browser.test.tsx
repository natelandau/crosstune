import { useRef, useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { afterAll, expect, it, vi } from 'vitest'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import {
  capoLabel,
  isTuningKey,
  tuningKeyInstrument,
  tuningLabel,
  type TuningKey,
} from '../../domain/instruments'
import { openTestDb } from '../../test/db'
import { pressPage } from '../../test/pressPage'
import { dataProviders } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { spokenKey } from '../../ui/keyName'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { DETAIL_LABELS, PART_MODE_LABELS, TRADITIONAL } from './detailFields'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { attributeLabel, type EditorId } from './attributeRows'
import { AttributeEditorBody } from './attributeEditors'
import { valuesFromRows } from './tuneFormValues'
import { useAttributeWrite, type AttributePatch } from './useAttributeWrite'
import { TuningEditor } from './TuningMenu'
import { useTune } from './useTune'
import { typeDate } from '../../test/dateField'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { CHANGE_HERE_ONLY, NAME_LABEL, renameTitle } from '../names/namesCopy'

const LABEL = 'Edit attribute'

afterAll(async () => {
  await page.viewport(390, 844)
})

function Harness({
  tuneId,
  id,
  onCommit,
}: {
  tuneId: string
  id: EditorId
  onCommit: (patch: AttributePatch) => void
}) {
  const view = useTune(tuneId)
  const write = useAttributeWrite(tuneId)
  const trigger = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState(false)
  if (!view) return null
  const button = (
    <button ref={trigger} type="button" onClick={() => setOpen(true)}>
      Open
    </button>
  )
  // A tuning has the editor that tunes and recordings share.
  const instrument = tuningKeyInstrument(id)
  if (instrument) {
    return (
      <>
        {button}
        <TuningEditor
          instrument={instrument}
          played={NO_INSTRUMENTS}
          tunings={view.tune.tunings}
          onChange={(patch) => write.write({ tuning: { instrument, patch } })}
          triggerRef={trigger}
          isOpen={open}
          onOpenChange={setOpen}
        />
      </>
    )
  }
  return (
    <>
      {button}
      <AttributeEditor
        label={LABEL}
        triggerRef={trigger}
        isOpen={open}
        onOpenChange={setOpen}
        stored={valuesFromRows(view.tune, view.userTune)}
        gone={false}
        onCommit={(patch) => {
          onCommit(patch)
          write.write(patch)
        }}
      >
        <AttributeEditorBody id={id as Exclude<EditorId, TuningKey>} view={view} write={write} />
      </AttributeEditor>
    </>
  )
}

async function open(
  id: EditorId,
  tune: Parameters<typeof createTune>[1] = { title: 'Reel', composer_names: [] },
) {
  await page.viewport(1280, 800)
  const db = openTestDb()
  const { tuneId } = await createTune(db, tune, { learned_from_names: [], status: 'learning' })
  const Data = dataProviders({ db })
  const onCommit = vi.fn<(patch: AttributePatch) => void>()
  const analytics = recordingAnalytics()
  renderWithProviders(
    <Data>
      <AnalyticsProvider client={analytics}>
        <Harness tuneId={tuneId} id={id} onCommit={onCommit} />
      </AnalyticsProvider>
    </Data>,
    { density: 'pointer' },
  )
  await page.getByRole('button', { name: 'Open' }).click()
  const name = isTuningKey(id) ? attributeLabel(id, NO_INSTRUMENTS) : LABEL
  await expect.element(page.getByRole('dialog', { name })).toBeVisible()
  return { db, tuneId, onCommit, analytics }
}

const dismiss = () => pressPage({ position: { x: 1200, y: 700 } })
const closed = () => expect.element(page.getByRole('dialog')).not.toBeInTheDocument()

it('saves a key pick and keeps modes reachable', async () => {
  const { db, tuneId } = await open('key')
  await page.getByRole('option', { name: spokenKey('D') }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.key).toBe('D')
  await page.getByRole('button', { name: new RegExp(`${PART_MODE_LABELS[0]}$`) }).click()
  await page.getByRole('option', { name: 'mixolydian' }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.modes).toEqual(['mixolydian'])
  expect((await db.tunes.get(tuneId))?.key).toBe('D')
})

it('keeps a stored mode this client does not know through a key pick', async () => {
  const { db, tuneId } = await open('key', {
    composer_names: [],
    title: 'Reel',
    modes: ['major', 'lydian'],
  })
  await page.getByRole('option', { name: spokenKey('D') }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.key).toBe('D')
  expect((await db.tunes.get(tuneId))?.modes).toEqual(['major', 'lydian'])
})

it('clears the key when the chosen one is pressed', async () => {
  const { db, tuneId } = await open('key', { composer_names: [], title: 'Reel', key: 'D' })
  await page.getByRole('option', { name: spokenKey('D') }).click()
  await expect.poll(async () => (await db.tunes.get(tuneId))?.key).toBeNull()
})

it('shows a capo only for a fretted instrument', async () => {
  await open('tuning:violin')
  await expect
    .element(page.getByRole('combobox', { name: tuningLabel('violin', NO_INSTRUMENTS) }))
    .toBeVisible()
  expect(
    page.getByRole('button', { name: new RegExp(capoLabel('violin', NO_INSTRUMENTS)) }).elements(),
  ).toHaveLength(0)
})

it('offers a capo for a guitar', async () => {
  await open('tuning:guitar')
  await expect
    .element(page.getByRole('button', { name: new RegExp(capoLabel('guitar', NO_INSTRUMENTS)) }))
    .toBeVisible()
})

const tuningOf = async (
  db: Awaited<ReturnType<typeof open>>['db'],
  tuneId: string,
  instrument: string,
) =>
  ((await db.tunes.get(tuneId))?.tunings as Record<string, { tuning?: string; capo?: number }>)[
    instrument
  ]

it('saves a violin tuning pick and closes', async () => {
  const { db, tuneId } = await open('tuning:violin')
  await page.getByRole('combobox', { name: tuningLabel('violin', NO_INSTRUMENTS) }).fill('Cross')
  await page.getByRole('option', { name: 'Cross A (AEAE)' }).click()
  await closed()
  await expect
    .poll(() => tuningOf(db, tuneId, 'violin'))
    .toMatchObject({ tuning: 'Cross A (AEAE)' })
})

it('saves a guitar tuning pick and stays open for its capo', async () => {
  const { db, tuneId } = await open('tuning:guitar')
  await page.getByRole('combobox', { name: tuningLabel('guitar', NO_INSTRUMENTS) }).fill('DADG')
  await page.getByRole('option', { name: 'DADGAD' }).click()
  await expect.poll(() => tuningOf(db, tuneId, 'guitar')).toMatchObject({ tuning: 'DADGAD' })
  // The capo is still there to set, in the same editor.
  await page.getByRole('button', { name: new RegExp(capoLabel('guitar', NO_INSTRUMENTS)) }).click()
  // As a sync from another device would, after the pick is saved.
  await db.tunes.update(tuneId, { tunings: { guitar: { tuning: 'Drop D (DADGBE)' } } })
  await page.getByRole('option', { name: '2', exact: true }).click()
  await dismiss()
  await closed()
  await expect
    .poll(() => tuningOf(db, tuneId, 'guitar'))
    .toEqual({ tuning: 'Drop D (DADGBE)', capo: 2 })
})

it('saves a typed learned-on date on a click outside', async () => {
  const { db, tuneId } = await open('learned_on')
  await typeDate(page.getByRole('dialog', { name: LABEL }), { year: 2019, month: 3, day: 14 })
  await dismiss()
  await closed()
  await expect
    .poll(async () => (await db.user_tunes.where('tune_id').equals(tuneId).first())?.learned_on)
    .toBe('2019-03-14')
})

const tuneRow = async (db: Awaited<ReturnType<typeof open>>['db'], tuneId: string) =>
  db.tunes.get(tuneId)

it.each([
  ['tune_type', () => page.getByRole('combobox', { name: DETAIL_LABELS.tune_type })],
  ['part_structure', () => page.getByRole('combobox', { name: DETAIL_LABELS.part_structure })],
  ['alternate_titles', () => page.getByRole('textbox', { name: DETAIL_LABELS.alternate_titles })],
  [
    'tuning:violin',
    () => page.getByRole('combobox', { name: tuningLabel('violin', NO_INSTRUMENTS) }),
  ],
  [
    'learned_on',
    () =>
      page.getByRole('group', { name: DETAIL_LABELS.learned_on }).getByRole('spinbutton').first(),
  ],
  ['key', () => page.getByRole('option', { name: spokenKey('A'), exact: true })],
  [
    'time_signature',
    () => page.getByRole('button', { name: new RegExp(DETAIL_LABELS.time_signature) }),
  ],
] as const)('opens %s with its first field focused', async (id, first) => {
  await open(id)
  await expect.element(first()).toHaveFocus()
})

it('saves typed text on Enter and closes', async () => {
  const { db, tuneId } = await open('part_structure')
  await expect
    .element(page.getByRole('combobox', { name: DETAIL_LABELS.part_structure }))
    .toHaveFocus()
  await userEvent.keyboard('AABBCC')
  await userEvent.keyboard('{Enter}')
  await closed()
  await expect.poll(async () => (await tuneRow(db, tuneId))?.part_structure).toBe('AABBCC')
})

it('saves the also known as titles on Enter', async () => {
  const { db, tuneId } = await open('alternate_titles')
  await page
    .getByRole('textbox', { name: DETAIL_LABELS.alternate_titles })
    .fill('Hop High, Big Sciota')
  await userEvent.keyboard('{Enter}')
  await closed()
  await expect
    .poll(async () => (await tuneRow(db, tuneId))?.alternate_titles)
    .toEqual(['Hop High', 'Big Sciota'])
})

it('saves a suggestion picked with the pointer and closes', async () => {
  const { db, tuneId } = await open('tune_type')
  await page.getByRole('combobox', { name: DETAIL_LABELS.tune_type }).fill('Ji')
  const jig = page.getByRole('option', { name: 'Jig', exact: true })
  await expect.element(jig).toBeVisible()
  await jig.click()
  await closed()
  await expect.poll(async () => (await tuneRow(db, tuneId))?.tune_type).toBe('Jig')
  await expect.poll(async () => (await tuneRow(db, tuneId))?.time_signature).toBe('6/8')
})

it('saves a suggestion picked from the keyboard and closes', async () => {
  const { db, tuneId } = await open('genre')
  await userEvent.keyboard('Blueg')
  await expect.element(page.getByRole('option', { name: 'Bluegrass' })).toBeVisible()
  await userEvent.keyboard('{ArrowDown}{Enter}')
  await closed()
  await expect.poll(async () => (await tuneRow(db, tuneId))?.genre).toBe('Bluegrass')
})

it('saves a time signature pick and closes', async () => {
  const { db, tuneId } = await open('time_signature')
  await page
    .getByRole('dialog', { name: LABEL })
    .getByRole('button', { name: new RegExp(`${DETAIL_LABELS.time_signature}$`) })
    .click()
  await page.getByRole('option', { name: '3/4' }).click()
  await closed()
  await expect.poll(async () => (await tuneRow(db, tuneId))?.time_signature).toBe('3/4')
})

it.each([
  [
    'composer',
    (db: CrosstuneDb, tuneId: string) => tuneRow(db, tuneId).then((t) => t?.composer_names),
  ],
  [
    'learned_from',
    (db: CrosstuneDb, tuneId: string) =>
      db.user_tunes
        .where('tune_id')
        .equals(tuneId)
        .first()
        .then((u) => u?.learned_from_names),
  ],
] as const)('edits %s as names, and saves them on dismiss', async (id, stored) => {
  const { db, tuneId } = await open(id)
  await expect.element(page.getByRole('textbox', { name: NAME_LABEL })).toHaveFocus()
  // The second name is still typed, not added, as the editor closes.
  await userEvent.keyboard('Uncle Dave{Enter}Henry Reed')
  await dismiss()
  await closed()
  await expect.poll(() => stored(db, tuneId)).toEqual(['Uncle Dave', 'Henry Reed'])
})

it.each([
  { field: 'composer', offered: true },
  { field: 'learned_from', offered: false },
] as const)('offers Traditional to $field: $offered', async ({ field, offered }) => {
  await open(field)
  await expect.element(page.getByRole('textbox', { name: NAME_LABEL })).toHaveFocus()
  const option = page.getByRole('option', { name: TRADITIONAL, exact: true })
  if (offered) await expect.element(option).toBeVisible()
  else expect(option.query()).toBeNull()
})

it.each(['composer', 'learned_from'] as const)(
  'reports a rename of a %s name here only',
  async (field) => {
    const { analytics } = await open(field, {
      title: 'Reel',
      composer_names: ['Kenny Baker'],
    })
    if (field === 'learned_from') {
      await userEvent.keyboard('Kenny Baker{Enter}')
    }
    await page.getByRole('button', { name: 'Kenny Baker', exact: true }).click()
    const rename = page.getByRole('dialog', { name: renameTitle('Kenny Baker') })
    await rename.getByRole('textbox', { name: NAME_LABEL }).fill('Kenneth Baker')
    await rename.getByRole('button', { name: CHANGE_HERE_ONLY }).click()
    await expect.element(rename).not.toBeInTheDocument()
    expect(analytics.sends().filter((send) => send.name === 'name_renamed')).toEqual([
      { name: 'name_renamed', props: { scope: 'here', field } },
    ])
  },
)
