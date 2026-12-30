import { page } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { importSheet, mountImport, storedTitles } from '../../../test/importSheet'
import type { LinksOutcome, SyncEngine } from '../../../sync/types'
import { BACK, CANCEL, CONTINUE } from '../../../ui/confirmCopy'
import {
  COLUMNS,
  IMPORT_TUNES,
  LOOKING_UP_LINKS,
  PASTE,
  PASTE_NOT_LOADED,
  PLAYLIST_LINK,
  REVIEW,
  addTunesLabel,
  editTuneName,
} from '../importCopy'
import { ReaderLoadError } from '../table/loadReader'
import { readMarkdownTable } from '../table/markdownTable'

vi.mock('../table/markdownTable', { spy: true })

const { button, dialog, openPaste, pageNamed, paste, pasteField } = importSheet
const LINK = 'https://youtu.be/abc'
const OTHER_LINK = 'https://youtu.be/def'
const NAMES: LinksOutcome = {
  kind: 'ok',
  links: [{ title: 'Lost Girl (Live)', track_title: null, performer: 'Tommy Jarrell' }],
}

beforeEach(() => page.viewport(390, 844))

/** An engine whose lookup ends only when the returned function is called. */
function heldLookup() {
  let answer = (_: LinksOutcome) => {}
  const signals: AbortSignal[] = []
  const resolveLinks: SyncEngine['resolveLinks'] = (_urls, signal) => {
    signals.push(signal)
    return new Promise((resolve) => {
      answer = resolve
    })
  }
  return { engine: { resolveLinks }, signals, release: () => answer(NAMES) }
}

/** Holds the next read of a paste until the returned function is called. */
function holdRead() {
  let release = () => {}
  vi.mocked(readMarkdownTable).mockReturnValueOnce(
    new Promise((resolve) => {
      release = () => resolve(null)
    }),
  )
  return () => release()
}

it('pastes a Markdown list through to the catalog', async () => {
  const { db } = mountImport()
  await paste('## Known\n- [ ] **Lost Girl** (A)\n- [x] Sally Ann')
  await button(addTunesLabel(2)).click()
  await expect.poll(() => storedTitles(db)).toEqual(['Lost Girl', 'Sally Ann'])
})

it('opens the columns of a pasted table, also offline', async () => {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  mountImport()
  await paste('Tune\tKey\nLost Girl\tA')
  await expect.element(pageNamed(COLUMNS)).toBeVisible()
})

it('says so when the code that reads a table does not load', async () => {
  vi.mocked(readMarkdownTable).mockRejectedValueOnce(new ReaderLoadError(new TypeError()))
  mountImport()
  await paste('Lost Girl')
  await expect.element(dialog().getByText(PASTE_NOT_LOADED)).toBeVisible()
  await button(CONTINUE).click()
  await expect.element(pageNamed(REVIEW)).toBeVisible()
})

it('ignores the read of a text that has changed since', async () => {
  mountImport()
  const release = holdRead()
  await paste('Lost Girl')
  await expect.element(button(CONTINUE)).toHaveAttribute('aria-busy', 'true')
  await pasteField().fill('Sally Ann')
  release()
  await expect.element(button(CONTINUE)).not.toHaveAttribute('aria-busy')
  await expect.element(pageNamed(PASTE)).toBeVisible()
  await button(CONTINUE).click()
  await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
})

it('ignores a read that ends after the person went back', async () => {
  mountImport()
  const release = holdRead()
  await paste('Lost Girl')
  await button(BACK).click()
  release()
  await openPaste()
  await expect.element(pasteField()).toHaveValue('Lost Girl')
  await expect.element(pageNamed(PASTE)).toBeVisible()
})

it('opens the playlist page with a pasted playlist link in place', async () => {
  const link = 'https://tidal.com/browse/playlist/0f3a4f0e-6a52-4a34-9a59-2b3b0d0d9f11'
  mountImport()
  await paste(`  ${link}\n`)
  await expect.element(pageNamed(PLAYLIST_LINK)).toBeVisible()
  await expect.element(dialog().getByRole('textbox', { name: PLAYLIST_LINK })).toHaveValue(link)
})

describe('links', () => {
  it('shows the progress of the lookup, then the titles', async () => {
    const lookup = heldLookup()
    mountImport({ engine: lookup.engine })
    await paste(LINK)
    // A screen reader reads the group's name as it takes the focus.
    await expect.element(dialog().getByRole('group', { name: LOOKING_UP_LINKS })).toHaveFocus()
    await expect
      .element(dialog().getByRole('progressbar', { name: LOOKING_UP_LINKS }))
      .toHaveAttribute('aria-valuemax', '1')
    lookup.release()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(dialog().getByText(/Tommy Jarrell/)).toBeVisible()
    // Back passes the page that only led on.
    await button(BACK).click()
    await expect.element(pageNamed(PASTE)).toBeVisible()
  })

  it('goes straight to the review offline', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    const resolveLinks = vi.fn<SyncEngine['resolveLinks']>()
    mountImport({ engine: { resolveLinks } })
    await paste(LINK)
    await expect.element(pageNamed(REVIEW)).toBeVisible()
    expect(resolveLinks).not.toHaveBeenCalled()
  })

  it('looks up again what could not be looked up offline, and keeps the edits', async () => {
    const onLine = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    const resolveLinks = vi.fn<SyncEngine['resolveLinks']>().mockResolvedValue(NAMES)
    mountImport({ engine: { resolveLinks } })
    await paste(`${OTHER_LINK}\n${LINK}\nCluck Old Hen https://youtu.be/ghi`)
    await importSheet.retitle(OTHER_LINK, 'Sally Ann')
    await importSheet.retitle('Cluck Old Hen', '')
    await button(BACK).click()
    onLine.mockReturnValue(true)
    window.dispatchEvent(new Event('online'))
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Lost Girl'))).toBeVisible()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(resolveLinks.mock.calls.map(([urls]) => urls)).toEqual([[LINK]])
  })

  it('does not look up again a link that the service has no title for', async () => {
    const resolveLinks = vi.fn<SyncEngine['resolveLinks']>().mockResolvedValue({
      kind: 'ok',
      links: [{ title: null, track_title: null, performer: null }],
    })
    mountImport({ engine: { resolveLinks } })
    await paste(LINK)
    await expect.element(button(editTuneName(LINK))).toBeVisible()
    await button(BACK).click()
    await button(CONTINUE).click()
    await expect.element(button(editTuneName(LINK))).toBeVisible()
    await button(BACK).click()
    // A changed list starts a new review, which the answer holds for too.
    await pasteField().fill(`${LINK}\nSally Ann`)
    await button(CONTINUE).click()
    await expect.element(button(editTuneName('Sally Ann'))).toBeVisible()
    expect(resolveLinks).toHaveBeenCalledTimes(1)
  })

  it('Back stops the lookup and ignores what comes later', async () => {
    const lookup = heldLookup()
    mountImport({ engine: lookup.engine })
    await paste(LINK)
    await expect.element(pageNamed(IMPORT_TUNES)).toBeVisible()
    await expect.poll(() => lookup.signals.length).toBe(1)
    await button(BACK).click()
    await expect.element(pageNamed(PASTE)).toBeVisible()
    expect(lookup.signals[0]?.aborted).toBe(true)
    lookup.release()
    await pasteField().fill('Sally Ann')
    await expect.element(pageNamed(PASTE)).toBeVisible()
  })

  it('Cancel stops the lookup once the person discards the import', async () => {
    const lookup = heldLookup()
    const { onClosed } = mountImport({ engine: lookup.engine })
    await paste(LINK)
    await expect.poll(() => lookup.signals.length).toBe(1)
    await button(CANCEL).click()
    expect(lookup.signals[0]?.aborted).toBe(false)
    await importSheet.discardReview()
    await expect.poll(() => onClosed.mock.calls.length).toBe(1)
    expect(lookup.signals[0]?.aborted).toBe(true)
  })
})
