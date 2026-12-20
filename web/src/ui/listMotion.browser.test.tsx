import { useEffect, useState } from 'react'
import { flushSync } from 'react-dom'
import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { renderWithProviders } from '../test/render'
import { isRowMoving } from '../test/rowMotion'
import { scrollerOf } from '../test/scroller'
import { rowsOf } from './reorder'
import { Row } from './Row'
import { RowList, RowListHeading } from './RowList'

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

function ManyTunes({ onEdit }: { onEdit: (edit: Edit) => void }) {
  const [titles, setTitles] = useState(MANY)
  useEffect(() => onEdit(setTitles), [onEdit])
  return (
    // A scroller of its own, as a pane is.
    <div style={{ height: 600, overflowY: 'auto' }}>
      <RowList label="Tunes" virtualized>
        {titles.map((title) =>
          title === HEADING ? (
            <RowListHeading key={title} id={title}>
              {title}
            </RowListHeading>
          ) : (
            <Row key={title} id={title} textValue={title} title={title} />
          ),
        )}
      </RowList>
    </div>
  )
}

async function mountedMany(): Promise<Edit> {
  let edit: Edit | null = null
  renderWithProviders(<ManyTunes onEdit={(next) => (edit = next)} />, {
    density: 'pointer',
  })
  await expect.element(page.getByRole('row', { name: 'Tune 00' })).toBeVisible()
  await expect.poll(() => edit).not.toBeNull()
  return edit!
}

const anyMoving = () => rowsOf(document.body).some(isRowMoving)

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

it('leaves no gap or missing row in a virtualized list when rows go while others slide', async () => {
  const edit = await mountedMany()
  const removed = MANY.filter((_, index) => index % 3 === 1 && index < 25)
  for (const title of removed) {
    edit((titles) => titles.filter((other) => other !== title))
    await new Promise(requestAnimationFrame)
  }
  await expect.element(page.getByRole('row', { name: removed.at(-1) })).not.toBeInTheDocument()
  await expect.poll(anyMoving).toBe(false)

  const rows = () =>
    rowsOf(document.body)
      .map((row) => ({ title: row.dataset.key, box: row.getBoundingClientRect() }))
      .sort((a, b) => a.box.top - b.box.top)
  const gaps = () => {
    const boxes = rows().map((row) => row.box)
    return boxes.slice(1).map((box, index) => box.top - boxes[index]!.bottom)
  }
  const left = MANY.filter((title) => !removed.includes(title)).slice(0, 12)
  await expect.poll(() => rows().map((row) => row.title)).toEqual(expect.arrayContaining(left))
  await expect.poll(() => gaps().filter((gap) => Math.abs(gap) >= 1)).toEqual([])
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
