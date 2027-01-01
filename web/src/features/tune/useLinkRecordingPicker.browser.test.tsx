import { act } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import type * as RecordingCommands from '../../commands/recordings'
import { linkRecordings } from '../../commands/recordings'
import { createTune, deleteTune, setArchived } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { recordingRow } from '../../test/rows'
import { CANCEL } from '../../ui/Confirm'
import { recordingAnalytics } from '../../usage/testing'
import { MOVE, RECORDING_NOT_LINKED, RECORDING_NOT_UNLINKED } from './linkRecordingCopy'
import type { LinkRecordingRow } from './linkRecordingGroups'
import { useLinkRecordingPicker, type LinkRecordingPicker } from './useLinkRecordingPicker'

vi.mock('../../commands/recordings', { spy: true })

let db: CrosstuneDb
let forkedDeer: { id: string; title: string }
let sallyAnn: string

beforeEach(async () => {
  db = openTestDb()
  forkedDeer = {
    id: (
      await createTune(
        db,
        { composer_names: [], title: 'Forked Deer' },
        { learned_from_names: [], status: 'known' },
      )
    ).tuneId,
    title: 'Forked Deer',
  }
  sallyAnn = (
    await createTune(
      db,
      { composer_names: [], title: 'Sally Ann' },
      { learned_from_names: [], status: 'known' },
    )
  ).tuneId
  await db.recordings.bulkPut([
    recordingRow('loose', { label: 'Porch jam', added_at: '2026-01-03T12:00:00.000Z' }),
    recordingRow('sally', {
      label: 'Fiddlers convention',
      tune_id: sallyAnn,
      added_at: '2026-01-02T12:00:00.000Z',
    }),
  ])
  // Read by the picker as the Recordings tab reads them: a deleted recording never shows, one
  // on a tune deleted before the visit is unfiled, and one on an archived tune keeps its tune.
  const oldJoe = (
    await createTune(
      db,
      { composer_names: [], title: 'Old Joe Clark' },
      { learned_from_names: [], status: 'known' },
    )
  ).tuneId
  const hen = await createTune(
    db,
    { composer_names: [], title: 'Cluck Old Hen' },
    { learned_from_names: [], status: 'known' },
  )
  await db.recordings.bulkPut([
    recordingRow('deleted', { deleted_at: '2026-01-02T00:00:00.000Z' }),
    recordingRow('orphan', { tune_id: oldJoe, added_at: '2026-01-01T10:00:00.000Z' }),
    recordingRow('archived', { tune_id: hen.tuneId, added_at: '2026-01-01T09:00:00.000Z' }),
  ])
  await deleteTune(db, oldJoe, { deleteRecordings: false })
  await setArchived(db, hen.userTuneId, true)
})

function setup() {
  const analytics = recordingAnalytics()
  const Data = dataProviders({ db, analytics })
  const report = vi.fn(async () => {})
  const picker: { current: LinkRecordingPicker } = { current: null as never }
  function Probe({ open }: { open: boolean }) {
    picker.current = useLinkRecordingPicker(open, forkedDeer, report)
    return null
  }
  const view = renderWithProviders(
    <Data>
      <Probe open />
    </Data>,
  )
  const reopen = (open: boolean) =>
    view.rerender(
      <Data>
        <Probe open={open} />
      </Data>,
    )
  return { picker, analytics, reopen, report }
}

type Picker = { current: LinkRecordingPicker }

const rows = (picker: Picker): LinkRecordingRow[] =>
  picker.current.groups
    ? [...picker.current.groups.notLinked, ...picker.current.groups.otherTunes]
    : []

async function rowFor(picker: Picker, id: string): Promise<LinkRecordingRow> {
  await expect.poll(() => rows(picker).some((row) => row.view.recording.id === id)).toBe(true)
  return rows(picker).find((row) => row.view.recording.id === id)!
}

// "id" for a row, "id@Tune" for one on another tune, with "+" once added this visit.
const shown = (picker: Picker) => {
  const summary = (row: LinkRecordingRow) =>
    `${row.view.recording.id}${row.origin.kind === 'otherTune' ? `@${row.origin.tuneTitle}` : ''}${row.added ? '+' : ''}`
  const groups = picker.current.groups
  return (
    groups && {
      notLinked: groups.notLinked.map(summary),
      otherTunes: groups.otherTunes.map(summary),
    }
  )
}

const tuneOf = async (id: string) => (await db.recordings.get(id))?.tune_id ?? null

const filedFrom = (from: string, tuneId: string) => ({
  name: 'recording_filed',
  props: expect.objectContaining({ from, tune_id: tuneId }),
})

async function moveSally(picker: Picker) {
  const row = await rowFor(picker, 'sally')
  act(() => picker.current.toggle(row))
  await page.getByRole('button', { name: MOVE }).click()
  await expect.poll(() => tuneOf('sally')).toBe(forkedDeer.id)
}

describe('useLinkRecordingPicker', () => {
  it('lists every other recording by where it is linked, leaving out deleted ones', async () => {
    const { picker } = setup()
    await expect
      .poll(() => shown(picker))
      .toEqual({
        notLinked: ['loose', 'orphan'],
        otherTunes: ['sally@Sally Ann', 'archived@Cluck Old Hen'],
      })
  })

  it('links an unfiled recording and keeps it in place', async () => {
    const { picker, analytics } = setup()
    const row = await rowFor(picker, 'loose')
    act(() => picker.current.toggle(row))
    await expect.poll(() => tuneOf('loose')).toBe(forkedDeer.id)
    await expect.poll(() => shown(picker)?.notLinked).toEqual(['loose+', 'orphan'])
    expect(analytics.sends()).toEqual([filedFrom('unfiled', forkedDeer.id)])
  })

  it('undo puts a linked recording back to no tune', async () => {
    const { picker, analytics } = setup()
    const row = await rowFor(picker, 'loose')
    act(() => picker.current.toggle(row))
    await expect.poll(() => shown(picker)?.notLinked).toEqual(['loose+', 'orphan'])
    const linked = await rowFor(picker, 'loose')
    act(() => picker.current.toggle(linked))
    await expect.poll(() => shown(picker)?.notLinked).toEqual(['loose', 'orphan'])
    expect(await tuneOf('loose')).toBeNull()
    expect(analytics.sends().map((send) => send.name)).toEqual([
      'recording_filed',
      'recording_unfiled',
    ])
  })

  it('asks before moving, and Cancel changes nothing', async () => {
    const { picker, analytics } = setup()
    const row = await rowFor(picker, 'sally')
    act(() => picker.current.toggle(row))
    await page.getByRole('button', { name: CANCEL }).click()
    await expect.element(page.getByRole('button', { name: MOVE })).not.toBeInTheDocument()
    expect(await tuneOf('sally')).toBe(sallyAnn)
    expect((await rowFor(picker, 'sally')).added).toBe(false)
    expect(analytics.sends()).toEqual([])
  })

  it('moves after Move and reports it from another tune', async () => {
    const { picker, analytics } = setup()
    await moveSally(picker)
    await expect
      .poll(() => shown(picker)?.otherTunes)
      .toEqual(['sally@Sally Ann+', 'archived@Cluck Old Hen'])
    expect(analytics.sends()).toEqual([filedFrom('other_tune', forkedDeer.id)])
  })

  it('undo puts a moved recording back on its tune', async () => {
    const { picker, analytics } = setup()
    await moveSally(picker)
    await expect.poll(() => picker.current.groups?.otherTunes[0]?.added).toBe(true)
    act(() => picker.current.toggle(picker.current.groups!.otherTunes[0]!))
    await expect.poll(() => tuneOf('sally')).toBe(sallyAnn)
    await expect.poll(() => picker.current.groups?.otherTunes[0]?.added).toBe(false)
    expect(analytics.sends()).toEqual([
      filedFrom('other_tune', forkedDeer.id),
      filedFrom('other_tune', sallyAnn),
    ])
  })

  it('undo of a move to a deleted tune leaves it unfiled', async () => {
    const { picker, analytics } = setup()
    await moveSally(picker)
    await expect.poll(() => picker.current.groups?.otherTunes[0]?.added).toBe(true)
    await deleteTune(db, sallyAnn, { deleteRecordings: false })
    act(() => picker.current.toggle(picker.current.groups!.otherTunes[0]!))
    await expect.poll(() => tuneOf('sally')).toBeNull()
    await expect.poll(() => shown(picker)?.notLinked).toEqual(['loose', 'sally', 'orphan'])
    expect(analytics.sends().map((send) => send.name)).toEqual([
      'recording_filed',
      'recording_unfiled',
    ])
  })

  it('ignores a second toggle while the first is in flight', async () => {
    const { picker } = setup()
    const row = await rowFor(picker, 'loose')
    const actual = await vi.importActual<typeof RecordingCommands>('../../commands/recordings')
    let settle = () => {}
    const gate = new Promise<void>((resolve) => {
      settle = resolve
    })
    const write = vi.mocked(linkRecordings)
    write.mockImplementationOnce(async (...args) => {
      await gate
      return actual.linkRecordings(...args)
    })
    act(() => picker.current.toggle(row))
    act(() => picker.current.toggle(row))
    settle()
    await expect.poll(() => tuneOf('loose')).toBe(forkedDeer.id)
    expect(write).toHaveBeenCalledTimes(1)
  })

  it.each([
    { search: 'porch', outcome: 'picked', linked: true },
    { search: '', outcome: 'dismissKeyboard', linked: false },
    { search: 'o', outcome: 'dismissKeyboard', linked: false },
    { search: 'soldier', outcome: 'dismissKeyboard', linked: false },
  ] as const)(
    'Enter in a search of "$search" gives $outcome, as Add Tunes does',
    async ({ search, outcome, linked }) => {
      const { picker } = setup()
      await rowFor(picker, 'loose')
      act(() => picker.current.setQuery(search))
      await expect.poll(() => picker.current.query).toBe(search)
      let submitted = ''
      act(() => {
        submitted = picker.current.submit()
      })
      expect(submitted).toBe(outcome)
      if (linked) await expect.poll(() => tuneOf('loose')).toBe(forkedDeer.id)
      else expect(await tuneOf('loose')).toBeNull()
    },
  )

  it('Enter in a blank search only closes the keyboard, even with one recording listed', async () => {
    for (const id of ['sally', 'orphan', 'archived']) {
      await db.recordings.update(id, { tune_id: forkedDeer.id })
    }
    const { picker } = setup()
    await expect.poll(() => rows(picker).map((row) => row.view.recording.id)).toEqual(['loose'])
    let submitted = ''
    act(() => {
      submitted = picker.current.submit()
    })
    expect(submitted).toBe('dismissKeyboard')
    expect(await tuneOf('loose')).toBeNull()
  })

  it('Enter leaves a lone match added in this visit as it is', async () => {
    const { picker } = setup()
    act(() => picker.current.setQuery('porch'))
    const row = await rowFor(picker, 'loose')
    act(() => picker.current.toggle(row))
    await expect.poll(async () => (await rowFor(picker, 'loose')).added).toBe(true)
    let submitted = ''
    act(() => {
      submitted = picker.current.submit()
    })
    expect(submitted).toBe('nothing')
    expect(await tuneOf('loose')).toBe(forkedDeer.id)
  })

  it.each([
    { change: 'link', undoes: false, message: RECORDING_NOT_LINKED },
    { change: 'undo', undoes: true, message: RECORDING_NOT_UNLINKED },
  ])(
    'reports a failed $change that ends after the sheet closes to the page',
    async ({ undoes, message }) => {
      const { picker, reopen, report } = setup()
      const refused = () => Promise.reject(new Error('Disk full'))
      if (undoes) {
        vi.mocked(linkRecordings).mockResolvedValueOnce({
          moved: [(await db.recordings.get('loose'))!],
          undo: refused,
        })
        const row = await rowFor(picker, 'loose')
        act(() => picker.current.toggle(row))
        await expect.poll(async () => (await rowFor(picker, 'loose')).added).toBe(true)
      } else vi.mocked(linkRecordings).mockImplementationOnce(refused)
      const row = await rowFor(picker, 'loose')
      act(() => picker.current.toggle(row))
      reopen(false)
      await expect
        .poll(() => report.mock.calls)
        .toEqual([[{ message, cause: new Error('Disk full') }]])
      expect(picker.current.error).toBeNull()
    },
  )
})
