import { useEffect, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { renderWithProviders } from '../test/render'
import { isRowMoving, rowGaps } from '../test/rowMotion'
import { scrollerOf } from '../test/scroller'
import { rowsOf } from './reorder'
import { Row } from './Row'
import { RowList, RowListHeading } from './RowList'
import { StatusGlyph } from './StatusGlyph'

const TITLES = ['Forked Deer', 'Angeline the Baker', 'Cluck Old Hen', "Soldier's Joy"]

type Edit = (update: (titles: string[]) => string[]) => void

function Tunes({ onEdit }: { onEdit: (edit: Edit) => void }) {
  const [titles, setTitles] = useState(TITLES)
  useEffect(() => onEdit(setTitles), [onEdit])
  return (
    <RowList label="Tunes">
      {titles.map((title) => (
        <Row key={title} id={title} textValue={title} title={title} />
      ))}
    </RowList>
  )
}

/** Mounts the list, then returns a change that lands in the page before any frame can run. */
async function mounted(): Promise<(update: (titles: string[]) => string[]) => Promise<void>> {
  let edit: Edit | null = null
  renderWithProviders(<Tunes onEdit={(next) => (edit = next)} />, { density: 'pointer' })
  await expect.element(page.getByRole('row', { name: "Soldier's Joy" })).toBeVisible()
  await expect.poll(() => edit).not.toBeNull()
  return async (update) => {
    flushSync(() => edit!(update))
    // The list hears of the new rows in a microtask, still before the next frame.
    await Promise.resolve()
  }
}

const moving = (name: string) => isRowMoving(page.getByRole('row', { name }).element())

/** A removed row's last frame, which lies in the list while it fades. */
const fading = () => document.querySelectorAll('[role="grid"] > [aria-hidden="true"]').length

it('slides the rows below a removed row up while the removed row fades', async () => {
  const change = await mounted()
  await change((titles) => titles.filter((title) => title !== 'Angeline the Baker'))
  expect(moving('Cluck Old Hen')).toBe(true)
  expect(moving("Soldier's Joy")).toBe(true)
  expect(moving('Forked Deer')).toBe(false)
  expect(fading()).toBe(1)
  await expect.poll(fading).toBe(0)
})

it('fades a new row in and slides the rows below it down', async () => {
  const change = await mounted()
  await change((titles) => [titles[0]!, 'Salt Creek', ...titles.slice(1)])
  expect(moving('Salt Creek')).toBe(true)
  expect(moving('Angeline the Baker')).toBe(true)
  expect(moving('Forked Deer')).toBe(false)
})

it('glides rows to their new places when the order changes', async () => {
  const change = await mounted()
  await change((titles) => [...titles].reverse())
  expect(TITLES.every(moving)).toBe(true)
})

it('slides a row on from where it is drawn when another change interrupts it', async () => {
  const change = await mounted()
  const top = () =>
    page.getByRole('row', { name: "Soldier's Joy" }).element().getBoundingClientRect().top
  const start = top()
  await change((titles) => titles.filter((title) => title !== 'Angeline the Baker'))
  // Partway through the slide, so the row is off its place by an amount the next change must keep.
  await expect.poll(() => start - top()).toBeGreaterThan(4)
  const drawn = top()
  await change((titles) => titles.filter((title) => title !== 'Cluck Old Hen'))
  expect(Math.abs(top() - drawn)).toBeLessThan(2)
})

it('moves nothing on first paint', async () => {
  await mounted()
  expect(TITLES.some(moving)).toBe(false)
})

const HEADING = 'Not Linked'
const MANY = Array.from({ length: 80 }, (_, i) => `Tune ${String(i).padStart(2, '0')}`)

function ManyTunes({
  onEdit,
  tunes = MANY,
  selecting = false,
  leading,
}: {
  onEdit: (edit: Edit) => void
  tunes?: string[]
  selecting?: boolean
  leading?: ReactNode
}) {
  const [titles, setTitles] = useState(tunes)
  useEffect(() => onEdit(setTitles), [onEdit])
  return (
    // A scroller of its own, as a pane is.
    <div style={{ height: 600, width: 320, overflowY: 'auto' }}>
      <RowList
        label="Tunes"
        virtualized
        selectionMode={selecting ? 'multiple' : 'none'}
        onRowGesture={() => {}}
      >
        {titles.map((title) =>
          title === HEADING ? (
            <RowListHeading key={title} id={title}>
              {title}
            </RowListHeading>
          ) : (
            <Row key={title} id={title} textValue={title} title={title} leading={leading} />
          ),
        )}
      </RowList>
    </div>
  )
}

async function mountedMany(tunes = MANY): Promise<Edit> {
  let edit: Edit | null = null
  renderWithProviders(<ManyTunes onEdit={(next) => (edit = next)} tunes={tunes} />, {
    density: 'pointer',
  })
  await expect.element(page.getByRole('row', { name: 'Tune 00' })).toBeVisible()
  await expect.poll(() => edit).not.toBeNull()
  return edit!
}

const heightOf = (title: string) =>
  document.querySelector<HTMLElement>(`[data-key="${title}"]`)?.offsetHeight ?? 0

const anyMoving = () => rowsOf(document.body).some(isRowMoving)

/** Checks that the rows settle one against the next, with the first of `titles` all drawn. */
async function expectNoGaps(titles: string[]) {
  await expect
    .poll(() => rowsOf(document.body).map((row) => row.dataset.key))
    .toEqual(expect.arrayContaining(titles.slice(0, 12)))
  await expect.poll(() => rowGaps().filter((gap) => Math.abs(gap) >= 1)).toEqual([])
}

it('slides the rows below a removed row up in a virtualized list', async () => {
  const edit = await mountedMany()
  edit((titles) => titles.filter((title) => title !== 'Tune 02'))
  await expect.poll(() => moving('Tune 05')).toBe(true)
  expect(moving('Tune 00')).toBe(false)
})

it('fades a new row in to a virtualized list', async () => {
  const edit = await mountedMany()
  edit((titles) => [titles[0]!, 'Tune 00a', ...titles.slice(1)])
  await expect.poll(() => moving('Tune 00a')).toBe(true)
})

it('glides rows to their new places when a virtualized list changes its order', async () => {
  const titles = MANY.slice(0, 12)
  const edit = await mountedMany(titles)
  edit((current) => [...current].reverse())
  await expect.poll(() => moving('Tune 00') && moving('Tune 11')).toBe(true)
  await expect.poll(anyMoving).toBe(false)
  expect(
    rowsOf(document.body)
      .map((row) => row.dataset.key)
      .sort(),
  ).toEqual(titles)
  await expectNoGaps(titles)
})

it('leaves no gap or missing row in a virtualized list when rows go while others slide', async () => {
  const edit = await mountedMany()
  const removed = MANY.filter((_, index) => index % 3 === 1 && index < 25)
  for (const title of removed) {
    edit((titles) => titles.filter((other) => other !== title))
    await new Promise(requestAnimationFrame)
  }
  await expect.element(page.getByRole('row', { name: removed.at(-1) })).not.toBeInTheDocument()
  await expect.poll(anyMoving).toBe(false)

  await expectNoGaps(MANY.filter((title) => !removed.includes(title)))
})

it('leaves no gap in a virtualized list as selecting starts, ends, and deletes rows', async () => {
  // The first titles grow by less than the mark's space, so one wraps only once the mark shows.
  const titles = Array.from({ length: 300 }, (_, index) =>
    [
      `Tune ${String(index).padStart(3, '0')}`,
      ...Array(index < 12 ? 6 + index : 0).fill('of'),
    ].join(' '),
  )
  let edit: Edit | null = null
  const onEdit = (next: Edit) => (edit = next)
  const list = (selecting: boolean) => (
    <ManyTunes
      onEdit={onEdit}
      tunes={titles}
      selecting={selecting}
      leading={<StatusGlyph status="known" />}
    />
  )
  const { rerender } = renderWithProviders(list(false), { density: 'pointer' })
  await expectNoGaps(titles)
  await expect.poll(() => edit).not.toBeNull()
  const heights = () => titles.slice(0, 12).map((title) => heightOf(title))
  const resting = heights()
  rerender(list(true))
  await expect
    .poll(() => heights().filter((height, index) => height > resting[index]!).length)
    .toBeGreaterThan(0)
  await expectNoGaps(titles)
  rerender(list(false))
  await expect.poll(heights).toEqual(resting)
  await expectNoGaps(titles)

  // A bulk delete ends selecting as its rows go.
  rerender(list(true))
  const left = titles.filter((_, index) => index % 3 !== 1)
  flushSync(() => edit!(() => left))
  rerender(list(false))
  await expect.element(page.getByRole('row', { name: 'Tune 001' })).not.toBeInTheDocument()
  await expectNoGaps(left)
})

it('moves no row and overlaps none as a virtualized list makes titles wrap', async () => {
  // Every third title wraps only once the mark shows, so the last rows drawn leave the page.
  const titles = MANY.map((title, index) =>
    [title, ...Array(index % 3 === 0 ? 11 : 0).fill('of')].join(' '),
  )
  const list = (selecting: boolean) => (
    <ManyTunes
      onEdit={() => {}}
      tunes={titles}
      selecting={selecting}
      leading={<StatusGlyph status="known" />}
    />
  )
  const { rerender } = renderWithProviders(list(false), { density: 'pointer' })
  await expectNoGaps(titles)
  const height = () => heightOf(titles[0]!)
  const resting = height()
  const overlaps = () => rowGaps().filter((gap) => gap <= -1).length
  for (const selecting of [true, false]) {
    const frames: { moving: boolean; overlaps: number }[] = []
    rerender(list(selecting))
    const changed = () => height() > resting === selecting
    for (let settled = 0; settled < 3; settled += changed() ? 1 : 0) {
      await new Promise(requestAnimationFrame)
      frames.push({ moving: anyMoving(), overlaps: overlaps() })
    }
    for (const frame of frames) expect(frame).toEqual({ moving: false, overlaps: 0 })
  }
})

it('holds a heading still when a virtualized list puts it in the place of a sliding row', async () => {
  const edit = await mountedMany()
  edit((titles) => titles.filter((title) => title !== 'Tune 02'))
  await expect.poll(() => moving('Tune 05')).toBe(true)
  edit((titles) => titles.map((title) => (title === 'Tune 05' ? HEADING : title)))
  await expect.element(page.getByRole('row', { name: HEADING })).toBeInTheDocument()
  expect(moving(HEADING)).toBe(false)
})

it('moves no row as a virtualized list scrolls rows in and out', async () => {
  await mountedMany()
  const frames: boolean[] = []
  let running = true
  const tick = () => {
    if (!running) return
    frames.push(anyMoving())
    requestAnimationFrame(tick)
  }
  tick()
  const scroller = scrollerOf(page.getByRole('grid').element())!
  try {
    // Tune 40 at the top.
    const rowHeight = page
      .getByRole('row', { name: 'Tune 00' })
      .element()
      .getBoundingClientRect().height
    // A few rows a frame, as a wheel or a fling scrolls, so each frame keeps some rows.
    for (let row = 4; row <= 40; row += 4) {
      scroller.scrollTop = row * rowHeight
      await new Promise(requestAnimationFrame)
    }
    await expect.element(page.getByRole('row', { name: 'Tune 40' })).toBeInTheDocument()
    await expect.element(page.getByRole('row', { name: 'Tune 00' })).not.toBeInTheDocument()
  } finally {
    running = false
  }
  expect(frames.filter(Boolean)).toEqual([])
})
