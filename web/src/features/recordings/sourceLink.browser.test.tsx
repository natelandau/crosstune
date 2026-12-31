import { expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { destination } from '../../layout/destinations'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { renderApp } from '../../test/renderApp'
import { recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { openOn } from './recordingCopy'
import { openTuneName } from './recordingNames'

const MIN_TOUCH_TARGET = 44
const TITLE = 'Old Joe Clark'

/** How many points of the column through the element's middle a tap gives to it. */
function tapHeight(element: Element): number {
  const { left, top, width, height } = element.getBoundingClientRect()
  const reach = 2 * MIN_TOUCH_TARGET
  let points = 0
  for (let y = Math.ceil(top) - reach; y < top + height + reach; y += 1) {
    if (element.contains(document.elementFromPoint(left + width / 2, y))) points += 1
  }
  return points
}

it('gives the links on a recording row a full touch target each', async () => {
  const db = openTestDb()
  await db.tunes.put(tuneRow('t1', TITLE))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  await db.recordings.put(
    recordingRow('rA', {
      tune_id: 't1',
      label: 'Fast version',
      duration_ms: 60_000,
      origin: 'slippery_hill',
      origin_url: 'https://www.slippery-hill.com/content/x',
    }),
  )
  const { router } = await renderApp({
    path: '/catalog/t1',
    db,
    density: 'touch',
  })
  const source = page.getByRole('link', { name: openOn('Slippery-Hill') })
  await expect.element(source).toBeVisible()
  await expect.poll(() => tapHeight(source.element())).toBeGreaterThanOrEqual(MIN_TOUCH_TARGET)

  await router.navigate(destination('recordings').root)
  const tune = page.getByRole('button', { name: openTuneName(TITLE) })
  await expect.element(tune).toBeVisible()
  await expect.poll(() => tapHeight(tune.element())).toBeGreaterThanOrEqual(MIN_TOUCH_TARGET)
  await expect.poll(() => tapHeight(source.element())).toBeGreaterThanOrEqual(MIN_TOUCH_TARGET)
})

it('leaves the title to the row when a playing recording has no details line', async () => {
  const label = 'Fast version'
  const db = openTestDb()
  await db.tunes.put(tuneRow('t1', TITLE))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  await db.recordings.put(
    recordingRow('rA', {
      tune_id: 't1',
      label,
      origin: 'slippery_hill',
      origin_url: 'https://www.slippery-hill.com/content/x',
    }),
  )
  await renderApp({
    path: '/catalog/t1',
    db,
    density: 'touch',
    player: fakePlayer({ item: { kind: 'recording', id: 'rA' } }),
    // Nothing is loaded into it, so the recording's length is unknown.
    playbackEngine: fakePlaybackEngine(),
  })
  const row = page.getByRole('row', { name: new RegExp(`^${label}`) })
  const title = row.getByText(label, { exact: true })
  await expect.element(row.getByRole('link', { name: openOn('Slippery-Hill') })).toBeVisible()
  const linkTakesTitle = () => {
    const { left, bottom } = title.element().getBoundingClientRect()
    return document.elementFromPoint(left + 8, bottom - 4)?.closest('a') !== null
  }
  await expect.poll(linkTakesTitle).toBe(false)
})
