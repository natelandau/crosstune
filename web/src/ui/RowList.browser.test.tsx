import { page, userEvent } from 'vitest/browser'
import { Pencil } from 'lucide-react'
import { beforeEach, expect, it, onTestFinished, vi } from 'vitest'
import { onPlatform } from '../test/platform'
import { fire } from '../test/gestures'
import { renderWithProviders } from '../test/render'
import { scrollerOf } from '../test/scroller'
import { Row } from './Row'
import { RowList, RowListNote } from './RowList'
import type { RowGesture } from './rowGestures'

const TUNES = Array.from({ length: 80 }, (_, i) => `Tune ${String(i).padStart(2, '0')}`)
const NOTE = 'A tip'
const SITE = 'Site'

beforeEach(() => {
  onPlatform('MacIntel')
})

/** Mounts rows with a note under the first, and returns what the list hears. */
async function mountList({
  virtualized = false,
  onReorder,
  open,
}: {
  virtualized?: boolean
  onReorder?: () => void
  /** The row whose page is open beside the list. */
  open?: string
} = {}) {
  const onRowGesture = vi.fn<(gesture: RowGesture) => void>()
  const onAction = vi.fn()
  const onSelectionChange = vi.fn()
  const onEdit = vi.fn()
  const onLink = vi.fn()
  renderWithProviders(
    <div style={{ height: 400, overflowY: 'auto' }}>
      <RowList
        label="Tunes"
        virtualized={virtualized}
        onRowGesture={onRowGesture}
        selectionMode={open ? 'single' : 'none'}
        selectionBehavior="replace"
        selectedKeys={new Set(open ? [open] : [])}
        onSelectionChange={onSelectionChange}
        onAction={open ? undefined : onAction}
        onReorder={onReorder}
      >
        {TUNES.flatMap((title, index) => [
          <Row
            key={title}
            id={title}
            textValue={title}
            title={title}
            detail={
              <a
                href="#site"
                onClick={(event) => {
                  event.preventDefault()
                  onLink()
                }}
              >
                {SITE}
              </a>
            }
            actions={[{ id: 'edit', label: 'Edit', icon: Pencil, onAction: onEdit }]}
          />,
          ...(index === 0
            ? [
                <RowListNote key="note" name="tip" label={NOTE}>
                  <p>{NOTE}</p>
                </RowListNote>,
              ]
            : []),
        ])}
      </RowList>
    </div>,
    { density: 'pointer' },
  )
  await expect.element(tune(0)).toBeVisible()
  const gestures = () => onRowGesture.mock.calls.map(([gesture]) => gesture)
  return { gestures, onAction, onSelectionChange, onEdit, onLink }
}

const tune = (index: number) => page.getByRole('row', { name: TUNES[index], exact: true })
const focusTune = async (index: number) => {
  ;(tune(index).element() as HTMLElement).focus()
  await expect.element(tune(index)).toHaveFocus()
}
const shiftAnd = (key: 'ArrowUp' | 'ArrowDown') => userEvent.keyboard(`{Shift>}{${key}}{/Shift}`)

it.each([false, true])(
  'extends past a note between rows, and not past the first row (virtualized: %s)',
  async (virtualized) => {
    const { gestures } = await mountList({ virtualized })
    await focusTune(0)
    await shiftAnd('ArrowUp')
    await shiftAnd('ArrowDown')
    await expect.element(tune(1)).toHaveFocus()
    await shiftAnd('ArrowUp')
    await expect.element(tune(0)).toHaveFocus()
    expect(gestures()).toEqual([
      { kind: 'extend', fromId: TUNES[0], toId: TUNES[1] },
      { kind: 'extend', fromId: TUNES[1], toId: TUNES[0] },
    ])
  },
)

it('extends to a row that a virtualized list has not drawn, and brings it into view', async () => {
  const { gestures } = await mountList({ virtualized: true })
  await focusTune(2)
  scrollerOf(page.getByRole('grid').element())!.scrollTop = 1500
  await expect.element(tune(3)).not.toBeInTheDocument()
  await shiftAnd('ArrowDown')
  await expect.element(tune(3)).toHaveFocus()
  await expect.element(tune(3)).toBeInViewport()
  expect(gestures()).toEqual([{ kind: 'extend', fromId: TUNES[2], toId: TUNES[3] }])
})

it('opens and selects nothing on Shift and an arrow key from a note', async () => {
  const { gestures, onSelectionChange } = await mountList({ open: TUNES[0] })
  await focusTune(0)
  await userEvent.keyboard('{ArrowDown}')
  await expect.element(page.getByRole('row', { name: NOTE })).toHaveFocus()
  await shiftAnd('ArrowDown')
  await expect.element(tune(1)).toHaveFocus()
  expect(onSelectionChange).not.toHaveBeenCalled()
  expect(gestures()).toEqual([])
})

it('drops a modified press when another button goes down before its release', async () => {
  const { gestures } = await mountList()
  const title = tune(2).element().querySelector('[data-row-title]')!
  const mouse = { bubbles: true, cancelable: true, metaKey: true, detail: 1 }
  fire(title, 'pointerdown', undefined, 'mouse', { metaKey: true })
  title.dispatchEvent(new MouseEvent('mousedown', { ...mouse, button: 0 }))
  const second = new MouseEvent('mousedown', { ...mouse, button: 2 })
  title.dispatchEvent(second)
  expect(second.defaultPrevented).toBe(false)
  title.dispatchEvent(new MouseEvent('click', mouse))
  expect(gestures()).toEqual([])
})

it('takes a modified click on a button in a row as a click on the row', async () => {
  onTestFinished(() => userEvent.unhover(document.body))
  const { gestures, onAction, onEdit } = await mountList()
  const edit = tune(2).getByRole('button', { name: 'Edit' })
  await edit.click({ modifiers: ['Meta'] })
  await edit.click({ modifiers: ['Shift'] })
  await expect.poll(gestures).toEqual([
    { kind: 'toggle', id: TUNES[2] },
    { kind: 'range', toId: TUNES[2] },
  ])
  expect(onEdit).not.toHaveBeenCalled()

  await edit.click()
  await expect.poll(() => onEdit.mock.calls.length).toBe(1)
  ;(edit.element() as HTMLElement).focus()
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => onEdit.mock.calls.length).toBe(2)
  expect(gestures()).toHaveLength(2)
  expect(onAction).not.toHaveBeenCalled()
})

it('leaves a modified click on a link in a row to the link', async () => {
  const { gestures, onLink } = await mountList()
  await tune(2)
    .getByRole('link', { name: SITE })
    .click({ modifiers: ['Meta'] })
  await expect.poll(() => onLink.mock.calls.length).toBe(1)
  expect(gestures()).toEqual([])
})

it.each([
  ['Cmd', { metaKey: true }],
  ['Control', { ctrlKey: true }],
])('starts no reorder drag from a press with %s on a Mac', async (_, modifier) => {
  const onReorder = vi.fn()
  await mountList({ onReorder })
  const title = tune(2).element().querySelector('[data-row-title]')!
  const box = title.getBoundingClientRect()
  const point = { x: box.left + 4, y: box.top + 4 }
  const below = { x: point.x, y: point.y + 100 }
  fire(title, 'pointerdown', point, 'mouse', modifier)
  fire(window, 'pointermove', below)
  expect(document.querySelector('[data-reordering]')).toBeNull()
  fire(window, 'pointerup', below)
  expect(onReorder).not.toHaveBeenCalled()
})

it('reports a click with Cmd or Shift, and opens nothing', async () => {
  const { gestures, onAction } = await mountList()
  await tune(2).click({ modifiers: ['Meta'] })
  await tune(4).click({ modifiers: ['Shift'] })
  await expect.poll(gestures).toEqual([
    { kind: 'toggle', id: TUNES[2] },
    { kind: 'range', toId: TUNES[4] },
  ])
  await expect.element(tune(4)).toHaveFocus()
  expect(onAction).not.toHaveBeenCalled()
})
