import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { act, render } from '@testing-library/react'
import { deleteScan } from '../../commands/scans'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import {
  ADD_SCANS,
  CHOOSE_SCAN_FILES,
  deleteScanName,
  INVERT,
  MOVE_EARLIER,
  MOVE_LATER,
  NEXT_SCAN,
  openScanName,
  PREVIOUS_SCAN,
  scanCount,
  scanName,
  SCANS,
  scanViewerName,
  SCAN_STORAGE_FULL,
  SCAN_UNREADABLE,
  ZOOM,
} from './scanCopy'
import { DOUBLE_TAP_MS } from './useScanViewer'
import { EDIT_TUNE, SCANS_SECTION } from '../tune/tuneScreenCopy'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { entitlementRow, jpegBlob, scanFile, scanRow, tuneRow, userTuneRow } from '../../test/rows'
import { useEntitlement } from '../../billing/usePlan'
import { CLOSE, DELETE } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { SCAN_STORAGE_FULL_ERROR, sortScans } from '../../db/scans'
import { SHARE } from '../recordings/export/exportCopy'
import { WORKING_DELAY_MS } from '../../ui/useWorking'

import { swipeLeft, tap } from '../../test/gestures'
import { stampAxes } from '../../test/render'
import { elementStill, pollStill } from '../../test/stillPoll'
import { renderApp } from '../../test/renderApp'
import { AppMotion } from '../../theme/motion'
import { TUNE } from '../tune/tunePageCopy'
import { ConfirmProvider } from '../../ui/Confirm'
import { ScanViewer } from './ScanViewer'
import { TUNE_LIST } from '../catalog/catalogCopy'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }
const AT = '2025-03-04T12:00:00.000Z'
const TITLE = "Soldier's Joy"

/** A tune with three scans, p0 to p2 in order, and two tunes with none. */
async function seed(db: CrosstuneDb) {
  await db.tunes.bulkPut([
    tuneRow('t1', TITLE, { key: 'D' }),
    tuneRow('t2', 'Cluck Old Hen'),
    tuneRow('t3', 'Turkey in the Straw'),
  ])
  await db.user_tunes.bulkPut([
    userTuneRow('u-t1', 't1'),
    userTuneRow('u-t2', 't2'),
    userTuneRow('u-t3', 't3'),
  ])
  for (let index = 0; index < 3; index++) {
    await db.scans.put(scanRow(`p${index}`, 't1', { position: index }))
    await db.scan_files.put(scanFile(`p${index}`, await jpegBlob(60, 80)))
  }
}

async function mount(path: string, frame = PHONE, density: 'touch' | 'pointer' = 'touch') {
  const db = openTestDb()
  await seed(db)
  const app = await renderApp({ path, db, frame, density })
  return { ...app, db }
}

const viewer = () => page.getByRole('dialog', { name: scanViewerName(TITLE) })
const pager = () => viewer().element().querySelector<HTMLElement>('[data-pager]')
const pageShown = () => {
  const element = pager()
  return element && element.clientWidth > 0
    ? Math.round(element.scrollLeft / element.clientWidth)
    : null
}
const scansSection = () =>
  page.getByRole('main', { name: TUNE }).getByRole('region', { name: SCANS_SECTION })
const thumbnail = (index: number) =>
  scansSection().getByRole('button', { name: openScanName(index), exact: true })
it('opens the viewer from a thumbnail at that scan, over the whole window', async () => {
  await mount('/catalog/t1')
  await thumbnail(1).click()
  await expect.element(viewer()).toBeVisible()
  await expect.element(viewer().getByText(scanCount(1, 3), { exact: true })).toBeVisible()
  await expect.poll(pageShown).toBe(1)
  await expect
    .poll(() => {
      const box = viewer().element().getBoundingClientRect()
      return [box.left, box.top, box.width, box.height]
    })
    .toEqual([0, 0, PHONE.width, PHONE.height])
})

it.each([
  ['phone', PHONE, true],
  ['wide', WIDE, false],
] as const)(
  'opens the viewer with a zoom only where the list is hidden, on %s',
  async (_, frame, zooms) => {
    await mount('/catalog/t1', frame)
    const original = document.startViewTransition.bind(document)
    const started = vi.fn(original)
    document.startViewTransition = started as typeof document.startViewTransition
    onTestFinished(() => {
      document.startViewTransition = original
    })
    await thumbnail(0).click()
    await expect.element(viewer()).toBeVisible()
    expect(started.mock.calls.length > 0).toBe(zooms)
  },
)

it("shows no spinner on a broken scan's Delete while the person decides", async () => {
  const { db } = await mount('/catalog/t1', PHONE, 'pointer')
  await db.scan_files.put(scanFile('p0', new Blob(['not an image'], { type: 'image/jpeg' })))
  await thumbnail(0).click()
  const remove = viewer().getByRole('button', { name: deleteScanName(0) })
  await expect.element(viewer().getByText(SCAN_UNREADABLE)).toBeVisible()
  await expect.element(remove).toBeVisible()
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    ;(remove.element() as HTMLElement).click()
    const question = page.getByRole('alertdialog')
    await elementStill(question).toBeVisible()
    // Past the working delay, inside act so any state its timer set has rendered before the read.
    await act(() => vi.advanceTimersByTimeAsync(WORKING_DELAY_MS * 2))
    const region = remove.element().nextElementSibling!
    expect(region.getAttribute('aria-live')).toBe('polite')
    expect(region.textContent).toBe('')
    expect(remove.element().getAttribute('aria-busy')).toBeNull()
    ;(question.getByRole('button', { name: DELETE }).element() as HTMLElement).click()
    await pollStill(async () => (await db.scans.get('p0'))?.deleted_at).not.toBeNull()
  } finally {
    vi.useRealTimers()
  }
})

it('pages with Next scan and Previous scan on pointer', async () => {
  await mount('/catalog/t1', WIDE, 'pointer')
  await thumbnail(0).click()
  await expect.element(viewer().getByText(scanCount(0, 3), { exact: true })).toBeVisible()
  await viewer().getByRole('button', { name: NEXT_SCAN }).click()
  await expect.element(viewer().getByText(scanCount(1, 3), { exact: true })).toBeVisible()
  await expect.poll(pageShown).toBe(1)
  await viewer().getByRole('button', { name: PREVIOUS_SCAN }).click()
  await expect.element(viewer().getByText(scanCount(0, 3), { exact: true })).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(viewer()).not.toBeInTheDocument()
})

it('offers paging controls on touch too, under the scans', async () => {
  await mount('/catalog/t1')
  await thumbnail(0).click()
  const image = viewer().getByRole('img', { name: scanName(0) })
  await expect.element(image).toBeVisible()
  await viewer().getByRole('button', { name: NEXT_SCAN }).click()
  await expect.element(viewer().getByText(scanCount(1, 3), { exact: true })).toBeVisible()
  await expect.element(viewer().getByRole('button', { name: PREVIOUS_SCAN })).toBeVisible()
  const controls = viewer().element().querySelector('[data-scan-controls]')!
  const shown = viewer().getByRole('img', { name: scanName(1) })
  await expect.element(shown).toBeVisible()
  // The scan sizes to the space above the bar rather than running under it.
  await expect
    .poll(
      () => shown.element().getBoundingClientRect().bottom <= controls.getBoundingClientRect().top,
    )
    .toBe(true)
})

it('zooms on a double tap', async () => {
  const db = openTestDb()
  await seed(db)
  let t = 1_000_000
  stampAxes({ density: 'touch' })
  render(
    <AppMotion>
      <ConfirmProvider>
        <ScanViewer
          tuneId="t1"
          startIndex={0}
          origin={{ context: 'tune' }}
          isOpen
          onOpenChange={() => {}}
          now={() => t}
        />
      </ConfirmProvider>
    </AppMotion>,
    { wrapper: dataProviders({ db }) },
  )
  const image = viewer().getByRole('img', { name: scanName(0) })
  await expect.element(image).toBeVisible()
  const zoom = viewer().getByRole('button', { name: ZOOM })
  await tap(image)
  t += DOUBLE_TAP_MS - 1
  await tap(image)
  await expect.element(zoom).toHaveAttribute('aria-pressed', 'true')
})

it('zooms the scan to twice its fitted width and back', async () => {
  await mount('/catalog/t1')
  await thumbnail(0).click()
  const image = viewer().getByRole('img', { name: scanName(0) })
  await expect.element(image).toBeVisible()
  const fitted = image.element().getBoundingClientRect().width
  const zoom = viewer().getByRole('button', { name: ZOOM })
  await zoom.click()
  await expect.element(zoom).toHaveAttribute('aria-pressed', 'true')
  await expect
    .poll(() => Math.round(image.element().getBoundingClientRect().width))
    .toBe(Math.round(fitted * 2))
  await zoom.click()
  await expect.element(zoom).toHaveAttribute('aria-pressed', 'false')
  await expect
    .poll(() => Math.round(image.element().getBoundingClientRect().width))
    .toBe(Math.round(fitted))
})

it('every scan and waveform element carries ph-no-capture', async () => {
  await mount('/catalog/t1')
  // A thumbnail's image arrives once its scan is decoded, so each is found by itself.
  for (const index of [0, 1, 2]) {
    await expect.element(thumbnail(index).getByRole('presentation')).toHaveClass('ph-no-capture')
  }
  await thumbnail(0).click()
  await expect
    .element(viewer().getByRole('img', { name: scanName(0) }))
    .toHaveClass('ph-no-capture')
})

it('inverts the scans from the toolbar', async () => {
  await mount('/catalog/t1')
  await thumbnail(0).click()
  const invert = viewer().getByRole('button', { name: INVERT })
  await invert.click()
  await expect.element(invert).toHaveAttribute('aria-pressed', 'true')
  await invert.click()
  await expect.element(invert).toHaveAttribute('aria-pressed', 'false')
})

it('closes on Escape and from Close, handing focus back to the thumbnail', async () => {
  await mount('/catalog/t1')
  await thumbnail(1).click()
  await expect.element(viewer()).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(viewer()).not.toBeInTheDocument()
  await expect.element(thumbnail(1)).toHaveFocus()
  await thumbnail(2).click()
  await viewer().getByRole('button', { name: CLOSE, exact: true }).click()
  await expect.element(viewer()).not.toBeInTheDocument()
  await expect.element(thumbnail(2)).toHaveFocus()
})

const storedOrder = async (db: CrosstuneDb) =>
  sortScans(
    (await db.scans.where('tune_id').equals('t1').toArray()).filter((row) => !row.deleted_at),
  ).map((row) => row.id)
const openMore = () => viewer().getByRole('button', { name: MORE_ACTIONS, exact: true }).click()
const menuItem = (name: string) => page.getByRole('menuitem', { name, exact: true })
/** The image source of the scan shown, which follows its scan through a move. */
const shownImage = (index: number) =>
  viewer()
    .getByRole('img', { name: scanName(index) })
    .element()
    .getAttribute('src')

it.each([
  ['first', 0, MOVE_EARLIER, MOVE_LATER],
  ['last', 2, MOVE_LATER, MOVE_EARLIER],
])('holds the move past the %s page disabled', async (_, index, blocked, open) => {
  await mount('/catalog/t1', WIDE, 'pointer')
  await thumbnail(index).click()
  await expect.element(viewer().getByText(scanCount(index, 3), { exact: true })).toBeVisible()
  await openMore()
  await expect.element(menuItem(blocked)).toHaveAttribute('aria-disabled', 'true')
  await expect.element(menuItem(open)).not.toHaveAttribute('aria-disabled', 'true')
})

it.each([
  [MOVE_EARLIER, 1, 0, ['p1', 'p0', 'p2']],
  [MOVE_LATER, 1, 2, ['p0', 'p2', 'p1']],
])('%s moves the open page by one and stays on it', async (move, from, to, order) => {
  const { db } = await mount('/catalog/t1', WIDE, 'pointer')
  await thumbnail(from).click()
  await expect.element(viewer().getByRole('img', { name: scanName(from) })).toBeVisible()
  const moved = shownImage(from)
  await openMore()
  await menuItem(move).click()
  await expect.poll(() => storedOrder(db)).toEqual(order)
  await expect.element(viewer().getByText(scanCount(to, 3), { exact: true })).toBeVisible()
  await expect.poll(pageShown).toBe(to)
  await expect.poll(() => shownImage(to)).toBe(moved)
})

it.each([
  ['a middle page opens the next', 1, 2, 1],
  ['the last page opens the one before', 2, 1, 1],
])('Delete asks first, and deleting %s', async (_, from, next, at) => {
  const { db } = await mount('/catalog/t1', WIDE, 'pointer')
  await thumbnail(from).click()
  await expect.element(viewer().getByRole('img', { name: scanName(next) })).toBeVisible()
  const expected = shownImage(next)
  await openMore()
  await menuItem(DELETE).click()
  const question = page.getByRole('alertdialog')
  await expect.element(question).toBeVisible()
  expect((await db.scans.get(`p${from}`))?.deleted_at).toBeNull()
  await question.getByRole('button', { name: DELETE, exact: true }).click()
  await expect.poll(async () => (await db.scans.get(`p${from}`))?.deleted_at).not.toBeNull()
  await expect.element(viewer().getByText(scanCount(at, 2), { exact: true })).toBeVisible()
  await expect.poll(pageShown).toBe(at)
  await expect.poll(() => shownImage(at)).toBe(expected)
})

it('says why the open page has not uploaded, and only on that page', async () => {
  const { db } = await mount('/catalog/t1', WIDE, 'pointer')
  await db.scan_files.put(
    scanFile('p1', await jpegBlob(60, 80), { origin: 'captured', error: SCAN_STORAGE_FULL_ERROR }),
  )
  await thumbnail(0).click()
  await expect.element(viewer().getByText(scanCount(0, 3), { exact: true })).toBeVisible()
  expect(viewer().getByText(SCAN_STORAGE_FULL).query()).toBeNull()
  await viewer().getByRole('button', { name: NEXT_SCAN }).click()
  await expect.element(viewer().getByText(SCAN_STORAGE_FULL)).toBeVisible()
})

it.each([
  ['offers Share where the browser can share the image', true],
  ['leaves Share out where the browser cannot share files', false],
])('%s', async (_, shareable) => {
  const share = vi.fn(async (_data: ShareData) => {})
  Object.defineProperty(navigator, 'canShare', { value: () => shareable, configurable: true })
  Object.defineProperty(navigator, 'share', { value: share, configurable: true })
  onTestFinished(() => {
    delete (navigator as { canShare?: unknown }).canShare
    delete (navigator as { share?: unknown }).share
  })
  await mount('/catalog/t1', WIDE, 'pointer')
  await thumbnail(1).click()
  await expect.element(viewer().getByRole('img', { name: scanName(1) })).toBeVisible()
  await openMore()
  await expect.element(menuItem(MOVE_EARLIER)).toBeVisible()
  if (!shareable) {
    expect(menuItem(SHARE).query()).toBeNull()
    return
  }
  await menuItem(SHARE).click()
  await expect.poll(() => share.mock.calls.length).toBe(1)
  const files = share.mock.calls[0]![0].files ?? []
  expect(files).toHaveLength(1)
  expect(files[0]!.type).toBe('image/jpeg')
})

it("opens a catalog row's scans from its Scans action, and only on a tune with scans", async () => {
  await mount('/catalog', WIDE, 'pointer')
  const grid = page.getByRole('grid', { name: TUNE_LIST })
  const row = grid.getByRole('row', { name: new RegExp(`^${TITLE}`) })
  await userEvent.hover(row)
  await row.getByRole('button', { name: SCANS, exact: true }).click()
  await expect.element(viewer()).toBeVisible()
  await expect.element(viewer().getByText(scanCount(0, 3), { exact: true })).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(viewer()).not.toBeInTheDocument()
  const bare = grid.getByRole('row', { name: /^Cluck Old Hen/ })
  await expect.element(bare.getByRole('button', { name: EDIT_TUNE })).toBeInTheDocument()
  expect(bare.getByRole('button', { name: SCANS, exact: true }).elements()).toHaveLength(0)
})

it("opens a list row's scans from its Scans action", async () => {
  const db = openTestDb()
  await seed(db)
  const list: LocalList = {
    id: 'l1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name: 'Thursday jam',
    position: 0,
  }
  const item: LocalListItem = {
    id: 'l1-t1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    list_id: 'l1',
    user_tune_id: 'u-t1',
    position: 0,
  }
  await db.lists.put(list)
  await db.list_items.put(item)
  await renderApp({ path: '/lists/l1', db, frame: WIDE, density: 'pointer' })
  const row = page.getByRole('grid', { name: TUNE_LIST }).getByRole('row', { name: /Soldier/ })
  await userEvent.hover(row)
  await row.getByRole('button', { name: SCANS, exact: true }).click()
  await expect.element(viewer()).toBeVisible()
})

it('hands focus back to the Scans control on pointer once a row-opened viewer closes', async () => {
  await mount('/catalog', WIDE, 'pointer')
  const row = page.getByRole('grid', { name: TUNE_LIST }).getByRole('row', {
    name: new RegExp(`^${TITLE}`),
  })
  await userEvent.hover(row)
  const scans = row.getByRole('button', { name: SCANS, exact: true })
  await scans.click()
  await expect.element(viewer()).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(viewer()).not.toBeInTheDocument()
  await expect.element(scans).toHaveFocus()
  // The list's arrows still work from the restored control.
  await userEvent.keyboard('{ArrowDown}')
  await expect
    .element(page.getByRole('grid', { name: TUNE_LIST }).getByRole('row', { name: /^Turkey/ }))
    .toHaveFocus()
})

it("hands focus to the row once a row-opened viewer's last scan is gone", async () => {
  const { db } = await mount('/catalog', WIDE, 'pointer')
  const row = page.getByRole('grid', { name: TUNE_LIST }).getByRole('row', {
    name: new RegExp(`^${TITLE}`),
  })
  await userEvent.hover(row)
  await row.getByRole('button', { name: SCANS, exact: true }).click()
  await expect.element(viewer()).toBeVisible()
  for (const id of ['p0', 'p1', 'p2']) await deleteScan(db, id)
  await expect.element(viewer()).not.toBeInTheDocument()
  await expect.element(row).toHaveFocus()
  await expect
    .element(row.getByRole('button', { name: SCANS, exact: true }))
    .not.toBeInTheDocument()
})

it('hands focus back to the Scans action on touch, leaving the row closed', async () => {
  const { router } = await mount('/catalog', PHONE, 'touch')
  const name = new RegExp(`^${TITLE}`)
  const row = page.getByRole('grid', { name: TUNE_LIST }).getByRole('row', { name })
  const scans = row.getByRole('button', { name: SCANS, exact: true })
  // The row gains Scans once the screen has read which tunes have scans.
  await expect.element(scans).toBeInTheDocument()
  // Held once found: the row leaves the accessibility tree while the viewer covers it.
  const swipeRow = row.element().querySelector<HTMLElement>('[data-swipe]')!
  const swipe = () => swipeRow.dataset.swipe
  // React Aria reports a touch press 80ms after its lift when no click follows, so the swipe's
  // report and the tap's both run on this clock, in the order a phone can produce them: the
  // finger lands on Scans, the swipe's report arrives and is refused, then the finger lifts
  // and the action's own report runs. The viewer's motion and the polls after need real
  // timers back.
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    // Past half of the three actions' width, so the release settles open.
    await swipeLeft(row, 200)
    await pollStill(swipe).toBe('open')
    // The revealed actions settle under the finger before a tap can land on it.
    await pollStill(() => {
      const box = scans.element().getBoundingClientRect()
      const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
      return hit !== null && scans.element().contains(hit)
    }).toBe(true)
    await tap(scans, { beforeLift: () => void vi.advanceTimersByTime(80) })
    vi.advanceTimersByTime(80)
  } finally {
    vi.useRealTimers()
  }
  await expect.element(viewer()).toBeVisible()
  await expect.poll(swipe).toBe('closed')
  // Every state the row takes from here on.
  const seen: string[] = []
  const observer = new MutationObserver(() => seen.push(swipeRow.dataset.swipe ?? ''))
  observer.observe(swipeRow, { attributes: true, attributeFilter: ['data-swipe'] })
  onTestFinished(() => observer.disconnect())
  // A real press, as a phone's tap ends in a click. A bare pointer down and up leaves React
  // Aria to click for it, which it reads as assistive technology.
  await viewer().getByRole('button', { name: CLOSE, exact: true }).click()
  await expect.element(viewer()).not.toBeInTheDocument()
  await expect.element(scans).toHaveFocus()
  // The row decides as focus arrives, so by now it has.
  expect(seen).toEqual([])
  // The tap on the action never pressed the row too.
  expect(router.state.location.pathname).toBe('/catalog')
})

it('opens and adds scans on a free plan', async () => {
  const db = openTestDb()
  await seed(db)
  await db.entitlements.put(entitlementRow())
  await renderApp({ path: '/catalog/t1', db, frame: WIDE, density: 'pointer' })
  // Until the row is read the plan is unknown, which limits nothing.
  await expect.poll(() => useEntitlement.sharedFor(db).get().value).toBeTruthy()

  await thumbnail(0).click()
  await expect.element(viewer().getByText(scanCount(0, 3), { exact: true })).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(viewer()).not.toBeInTheDocument()

  // Choosing a file goes around the native picker, so Add itself is checked by what it opens.
  const picked = vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(() => {})
  onTestFinished(() => picked.mockRestore())
  await scansSection().getByRole('button', { name: ADD_SCANS }).click()
  await expect.poll(() => picked.mock.calls.length).toBe(1)
  await userEvent.upload(
    page.getByLabelText(CHOOSE_SCAN_FILES),
    new File([await jpegBlob(60, 80)], 'page.jpg', { type: 'image/jpeg' }),
  )
  await expect.element(thumbnail(3)).toBeVisible()
})

it("opens a catalog row's scans on a free plan", async () => {
  const db = openTestDb()
  await seed(db)
  await db.entitlements.put(entitlementRow())
  await renderApp({ path: '/catalog', db, frame: WIDE, density: 'pointer' })
  await expect.poll(() => useEntitlement.sharedFor(db).get().value).toBeTruthy()
  const row = page
    .getByRole('grid', { name: TUNE_LIST })
    .getByRole('row', { name: new RegExp(`^${TITLE}`) })
  await userEvent.hover(row)
  await row.getByRole('button', { name: SCANS, exact: true }).click()
  await expect.element(viewer()).toBeVisible()
})
