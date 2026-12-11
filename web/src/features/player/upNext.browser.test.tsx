import { page, userEvent } from 'vitest/browser'
import { expect, it } from 'vitest'
import { activeItems } from '../../commands/lists'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { moveRowLabel } from '../../ui/reorder'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { linkRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { BACK } from '../../ui/confirmCopy'
import { SHUFFLE } from '../lists/listPlayCopy'
import { NOT_PLAYABLE } from '../lists/listsCopy'
import { HIDE_PLAYER, NOW_PLAYING, REMOVE_FROM_LIST, UP_NEXT } from './fullPlayerCopy'
import { PLAYER_REGION } from './playerCopy'
import { OPEN_RECORDING, PLAY } from './transportCopy'

const PHONE = { width: 390, height: 844 }
const AT = '2026-01-01T00:00:00.000Z'
const TUNES = [
  ['t1', 'Old Joe Clark'],
  ['t2', 'Forked Deer'],
  ['t3', "Soldier's Joy"],
] as const

/** Thursday jam: three tunes, each with a three-second recording this device holds. */
async function seedList(db: CrosstuneDb) {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  for (const [position, [id, title]] of TUNES.entries()) {
    await db.tunes.put(tuneRow(id, title))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
    await db.recordings.put(
      recordingRow(`r-${id}`, {
        tune_id: id,
        label: `${title} recording`,
        duration_ms: 3000,
        source_duration_ms: 3000,
      }),
    )
    await db.recording_files.put(
      recordingFile(`r-${id}`, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
    const item: LocalListItem = {
      id: `i-${id}`,
      ...row,
      list_id: 'l1',
      user_tune_id: `u-${id}`,
      position,
    }
    await db.list_items.put(item)
  }
  const list: LocalList = { id: 'l1', ...row, name: 'Thursday jam', position: 0 }
  await db.lists.put(list)
}

const upNextList = () => page.getByRole('grid', { name: UP_NEXT })

/** Plays Thursday jam from its first tune and opens Up Next from the full player. */
async function openUpNext({ before }: { before?: (db: CrosstuneDb) => Promise<unknown> } = {}) {
  const db = openTestDb()
  await seedList(db)
  await before?.(db)
  const analytics = recordingAnalytics()
  await renderApp({
    path: '/lists/l1',
    db,
    frame: PHONE,
    playbackEngine: fakePlaybackEngine(),
    wrap: (root) => <AnalyticsProvider client={analytics}>{root}</AnalyticsProvider>,
  })
  const play = page.getByRole('main').getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).toBeEnabled()
  await play.click()
  await page
    .getByRole('region', { name: PLAYER_REGION })
    .getByRole('button', { name: OPEN_RECORDING('Old Joe Clark recording') })
    .click()
  const sheet = page.getByRole('dialog', { name: 'Old Joe Clark recording' })
  await sheet.getByRole('button', { name: UP_NEXT, exact: true }).click()
  await expect.element(upNextList()).toBeVisible()
  return { db, sheet, analytics }
}

const upNextRow = (title: string) => upNextList().getByRole('row', { name: new RegExp(title) })
const upNextTitles = () =>
  [...upNextList().element().querySelectorAll('[role="row"] [data-row-title]')].map(
    (title) => title.textContent,
  )
const storedOrder = async (db: CrosstuneDb) => (await activeItems(db, 'l1')).map((item) => item.id)

it('dragging in Up Next reorders the list', async () => {
  const { db, analytics } = await openUpNext()
  await expect.poll(upNextTitles).toEqual(['Forked Deer', "Soldier's Joy"])

  const move = upNextList().getByRole('button', { name: moveRowLabel("Soldier's Joy") })
  ;(upNextRow("Soldier's Joy").element() as HTMLElement).focus()
  for (let step = 0; step < 4 && document.activeElement !== move.element(); step++) {
    const before = document.activeElement
    await userEvent.keyboard('{ArrowRight}')
    await expect.poll(() => document.activeElement).not.toBe(before)
  }
  await expect.element(move).toHaveFocus()
  const dropTarget = () => document.activeElement?.getAttribute('aria-label')
  await userEvent.keyboard('{Enter}')
  await expect.poll(dropTarget).toMatch(/^Insert /)
  for (let step = 0; step < 4 && !dropTarget()?.startsWith('Insert before'); step++) {
    const before = dropTarget()
    await userEvent.keyboard('{ArrowUp}')
    await expect.poll(dropTarget).not.toBe(before)
  }
  expect(dropTarget()).toMatch(/^Insert before Forked Deer/)
  await userEvent.keyboard('{Enter}')

  await expect.poll(() => storedOrder(db)).toEqual(['i-t1', 'i-t3', 'i-t2'])
  await expect.poll(upNextTitles).toEqual(["Soldier's Joy", 'Forked Deer'])
  expect(analytics.sends().filter((send) => send.name === 'list_reordered')).toEqual([
    { name: 'list_reordered', props: { list_id: 'l1', source: 'player' } },
  ])
})

it('Remove from List in Up Next removes the tune', async () => {
  const { db, analytics } = await openUpNext()

  await upNextRow('Forked Deer').click({ button: 'right' })
  await page.getByRole('menuitem', { name: REMOVE_FROM_LIST }).click()

  await expect.poll(() => storedOrder(db)).toEqual(['i-t1', 'i-t3'])
  await expect.poll(upNextTitles).toEqual(["Soldier's Joy"])
  expect(analytics.sends().filter((send) => send.name === 'tunes_removed_from_list')).toEqual([
    {
      name: 'tunes_removed_from_list',
      props: { list_id: 'l1', count_bucket: '1-9', source: 'player' },
    },
  ])
})

it('leaves Up Next for the track, focus on Hide Player, once one tune is left', async () => {
  const { sheet } = await openUpNext()

  for (const title of ['Forked Deer', "Soldier's Joy"]) {
    await upNextRow(title).click({ button: 'right' })
    await page.getByRole('menuitem', { name: REMOVE_FROM_LIST }).click()
  }

  await expect.element(upNextList()).not.toBeInTheDocument()
  await expect.element(sheet.getByRole('button', { name: HIDE_PLAYER })).toHaveFocus()
})

it('Up Next is read-only with shuffle on', async () => {
  const { sheet } = await openUpNext()
  await expect.element(upNextRow('Forked Deer')).toBeVisible()

  await sheet.getByRole('button', { name: SHUFFLE }).click()
  await expect
    .element(sheet.getByRole('button', { name: SHUFFLE }))
    .toHaveAttribute('aria-pressed', 'true')

  await expect.poll(() => upNextTitles().length).toBe(2)
  for (const [, title] of TUNES.slice(1)) {
    expect(
      upNextList()
        .getByRole('button', { name: moveRowLabel(title) })
        .query(),
    ).toBeNull()
  }
  await upNextRow('Forked Deer').click({ button: 'right' })
  expect(page.getByRole('menuitem').query()).toBeNull()
})

const nowPlayingRow = () => page.getByRole('grid', { name: NOW_PLAYING }).getByRole('row')

it('a tap jumps, focus lands on Now Playing, and nothing after the last tune shows', async () => {
  await openUpNext()

  await upNextRow("Soldier's Joy").click()

  await expect.element(nowPlayingRow()).toHaveTextContent("Soldier's Joy")
  await expect.element(nowPlayingRow()).toHaveFocus()
  await expect.element(upNextList()).not.toBeInTheDocument()
  expect(page.getByRole('heading', { name: UP_NEXT, exact: true }).query()).toBeNull()
})

/** Takes Forked Deer's audio away, here and on the server. */
async function silenceForkedDeer(db: CrosstuneDb) {
  await db.recordings.update('r-t2', { state: 'pending_upload' })
  await db.recording_files.delete('r-t2')
}

it.each([
  ['cannot play now', 'after', silenceForkedDeer],
  ['could not play when the list started', 'before', silenceForkedDeer],
] as const)(
  'a tune that %s shows in list order, faded with why, and a tap leaves it',
  async (_, when, silence) => {
    const { db } = await openUpNext(when === 'before' ? { before: silence } : {})
    if (when === 'after') await silence(db)

    await expect.element(upNextRow('Forked Deer')).toHaveTextContent(NOT_PLAYABLE)
    expect(upNextTitles()).toEqual(['Forked Deer', "Soldier's Joy"])
    await expect.element(upNextRow("Soldier's Joy")).not.toHaveTextContent(NOT_PLAYABLE)

    await upNextRow('Forked Deer').click()
    await expect.element(nowPlayingRow()).toHaveTextContent('Old Joe Clark')
    expect(upNextTitles()).toEqual(['Forked Deer', "Soldier's Joy"])
  },
)

it('Up Next hides a playing embed until Back, and keeps it playing', async () => {
  const db = openTestDb()
  await seedList(db)
  await db.recording_links.put(
    linkRow('k1', 't1', {
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      provider: 'youtube',
      provider_ref: 'dQw4w9WgXcQ',
      title: 'Old Joe Clark on YouTube',
    }),
  )
  await renderApp({ path: '/catalog/t1', db, frame: PHONE, playbackEngine: fakePlaybackEngine() })
  await page.getByRole('row', { name: /Old Joe Clark on YouTube/ }).click()
  await expect.poll(() => document.querySelector('iframe')).not.toBeNull()
  const frame = document.querySelector('iframe')!
  const layer = () => getComputedStyle(document.querySelector('[data-embed-host]')!).visibility
  await page
    .getByRole('region', { name: PLAYER_REGION })
    .getByRole('button', { name: OPEN_RECORDING('Old Joe Clark on YouTube') })
    .click()
  const sheet = page.getByRole('dialog', { name: 'Old Joe Clark on YouTube' })
  await expect.poll(layer).toBe('visible')

  await sheet.getByRole('button', { name: UP_NEXT, exact: true }).click()
  await expect.element(nowPlayingRow()).toBeVisible()
  await expect.poll(layer).toBe('hidden')

  await sheet.getByRole('button', { name: BACK }).click()
  await expect.element(sheet.getByRole('button', { name: UP_NEXT, exact: true })).toHaveFocus()
  await expect.poll(layer).toBe('visible')
  expect(document.querySelector('iframe')).toBe(frame)
})
