import { useEffect, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { page } from 'vitest/browser'
import { expect, it } from 'vitest'
import { renderWithProviders } from '../test/render'
import { isRowMoving, rowGaps } from '../test/rowMotion'
import { rowsOf } from './reorder'
import { Row } from './Row'
import { RowList } from './RowList'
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

it('takes a removed row out of the page', async () => {
  const change = await mounted()
  await change((titles) => titles.filter((title) => title !== 'Angeline the Baker'))
  await expect.poll(() => page.getByText('Angeline the Baker').elements()).toHaveLength(0)
})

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
        {titles.map((title) => (
          <Row key={title} id={title} textValue={title} title={title} leading={leading} />
        ))}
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

it('keeps every row, with no gap, when a virtualized list changes its order', async () => {
  const titles = MANY.slice(0, 12)
  const edit = await mountedMany(titles)
  edit((current) => [...current].reverse())
  const shownKeys = () =>
    rowsOf(document.body)
      .map((row) => ({ key: row.dataset.key, top: row.getBoundingClientRect().top }))
      .sort((a, b) => a.top - b.top)
      .map(({ key }) => key)
  await expect.poll(shownKeys).toEqual([...titles].reverse())
  await expect.poll(anyMoving).toBe(false)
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

it('overlaps no rows as a virtualized list makes titles wrap', async () => {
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
    const frames: number[] = []
    rerender(list(selecting))
    const changed = () => height() > resting === selecting
    for (let settled = 0; settled < 3; settled += changed() ? 1 : 0) {
      await new Promise(requestAnimationFrame)
      frames.push(overlaps())
    }
    expect(frames.filter((count) => count > 0)).toEqual([])
  }
})
