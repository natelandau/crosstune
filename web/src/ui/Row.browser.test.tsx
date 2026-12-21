import { Pencil, Trash2 } from 'lucide-react'
import { useState } from 'react'
import { Button, type Selection } from 'react-aria-components'
import { MotionConfig } from 'motion/react'
import { page, userEvent } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { contrastRatio, paintedBackground } from '../test/contrast'
import { fire, longPress, swipeLeft } from '../test/gestures'
import { emulateReducedMotion } from '../test/reducedMotion'
import { renderWithProviders } from '../test/render'
import { rowGaps } from '../test/rowMotion'
import { scrollerOf } from '../test/scroller'
import { CANCEL } from './Confirm'
import { KeyPill } from './KeyPill'
import { MORE } from './menuCopy'
import { rowsOf } from './reorder'
import { Row } from './Row'
import { RowList, RowListHeading, RowListNote } from './RowList'
import { Sheet } from './Sheet'
import type { RowGesture } from './rowGestures'
import { StatusGlyph } from './StatusGlyph'

const actions = [{ id: 'edit', label: 'Edit', icon: Pencil, onAction: vi.fn() }]

it('reveals a row action to the keyboard', async () => {
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Soldier's Joy" title="Soldier's Joy" actions={actions} />
    </RowList>,
    { density: 'pointer' },
  )
  await userEvent.keyboard('{Tab}{ArrowRight}')
  const edit = page.getByRole('button', { name: 'Edit' })
  await expect.element(edit).toHaveFocus()
  await expect.poll(() => Number(getComputedStyle(edit.element()).opacity)).toBe(1)
})

function PinningRow({ more }: { more: boolean }) {
  const [pinned, setPinned] = useState(false)
  // A pin is a database write, so the action goes away a moment after the press.
  const pin = () => void setTimeout(() => setPinned(true), 50)
  return (
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="Soldier's Joy"
        title="Soldier's Joy"
        actions={pinned ? [] : [{ id: 'pin', label: 'Pin', icon: Pencil, onAction: pin }]}
        more={more ? [{ id: 'delete', label: 'Delete', icon: Trash2, onAction: vi.fn() }] : []}
      />
    </RowList>
  )
}

it.each([
  ['the More button', true],
  ['the row, with no More button', false],
])('moves focus to %s when the focused action goes away', async (_, more) => {
  renderWithProviders(<PinningRow more={more} />, { density: 'pointer' })
  await userEvent.keyboard('{Tab}{ArrowRight}')
  await expect.element(page.getByRole('button', { name: 'Pin' })).toHaveFocus()
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => page.getByRole('button', { name: 'Pin' }).query()).toBeNull()
  const target = more ? page.getByRole('button', { name: MORE }) : page.getByRole('row')
  await expect.element(target).toHaveFocus()
})

it('hides a resting action from sight but not from assistive tech', async () => {
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Forked Deer" title="Forked Deer" actions={actions} />
    </RowList>,
    { density: 'pointer' },
  )
  const edit = page.getByRole('button', { name: 'Edit' })
  await expect.element(edit).toBeInTheDocument()
  await expect.poll(() => Number(getComputedStyle(edit.element().parentElement!).opacity)).toBe(0)
})

it('keeps the key pill on screen beside a long title on a 390px row', async () => {
  await page.viewport(390, 844)
  renderWithProviders(
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="t"
        title="The Ladies of Carrick on the Long Road Home to Kilkenny"
        leading={<StatusGlyph status="learning" />}
        detail="Violin Cross A (AEAE), capo 2"
        trailing={<KeyPill value="A" compact />}
      />
    </RowList>,
    { density: 'pointer' },
  )
  const pill = page.getByText('A', { exact: true })
  await expect.element(pill).toBeVisible()
  expect(pill.element().getBoundingClientRect().right).toBeLessThanOrEqual(390)
})

it('opens the row menu on right-click', async () => {
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Waynesboro" title="Waynesboro" actions={actions} />
    </RowList>,
    { density: 'pointer' },
  )
  await page.getByRole('row', { name: /Waynesboro/ }).click({ button: 'right' })
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toBeVisible()
})

it('opens the row menu from the keyboard and runs an item', async () => {
  const onAction = vi.fn()
  const menu = [
    { id: 'edit', label: 'Edit', icon: Pencil, onAction },
    { id: 'delete', label: 'Delete', icon: Trash2, tone: 'danger' as const, onAction: vi.fn() },
  ]
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Red Haired Boy" title="Red Haired Boy" menu={menu} />
    </RowList>,
    { density: 'pointer' },
  )
  await userEvent.keyboard('{Tab}{Shift>}{F10}{/Shift}')
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => onAction.mock.calls.length).toBe(1)
})

it('keeps 44px rows at the large size on touch', async () => {
  document.documentElement.dataset.textSize = 'large'
  try {
    renderWithProviders(
      <RowList label="Tunes">
        <Row id="1" textValue="Cluck Old Hen" title="Cluck Old Hen" />
      </RowList>,
      { density: 'touch' },
    )
    const row = page.getByRole('row', { name: /Cluck Old Hen/ })
    await expect.element(row).toBeVisible()
    await expect.poll(() => row.element().getBoundingClientRect().height).toBeGreaterThanOrEqual(44)
  } finally {
    delete document.documentElement.dataset.textSize
  }
})

it.each(['light', 'dark'] as const)(
  'dims a row in %s with a text color that keeps text contrast',
  async (scheme) => {
    renderWithProviders(
      <RowList label="Tunes">
        <Row id="1" textValue="Old Joe" title="Old Joe" detail="Archived" dimmed />
        <Row id="2" textValue="Kesh" title="Kesh" />
      </RowList>,
      { scheme },
    )
    const title = page.getByText('Old Joe', { exact: true })
    const detail = page.getByText('Archived', { exact: true })
    const plain = page.getByText('Kesh', { exact: true })
    const ratioOf = (element: Element) =>
      contrastRatio(getComputedStyle(element).color, paintedBackground(element))
    await expect.element(title).toBeVisible()
    await expect.poll(() => ratioOf(title.element())).toBeLessThan(ratioOf(plain.element()))
    await expect.poll(() => ratioOf(title.element())).toBeGreaterThanOrEqual(4.5)
    await expect.poll(() => ratioOf(detail.element())).toBeGreaterThanOrEqual(4.5)
    const row = page.getByRole('row', { name: /Old Joe/ })
    await expect.poll(() => getComputedStyle(row.element()).opacity).toBe('1')
  },
)

it.each([
  ['pointer', 24],
  ['touch', 44],
] as const)('a %s row with actions reaches the target height', async (density, min) => {
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Boil Them Cabbage" title="Boil Them Cabbage" actions={actions} />
    </RowList>,
    { density },
  )
  const row = page.getByRole('row', { name: /Boil Them/ })
  await expect.element(row).toBeVisible()
  await expect.poll(() => row.element().getBoundingClientRect().height).toBeGreaterThanOrEqual(min)
})

function EditingRow() {
  const [editing, setEditing] = useState(false)
  return (
    <>
      <RowList label="Tunes">
        <Row
          id="1"
          textValue="Cotton Eyed Joe"
          title="Cotton Eyed Joe"
          actions={[{ id: 'edit', label: 'Edit', icon: Pencil, onAction: () => setEditing(true) }]}
        />
      </RowList>
      <Sheet isOpen={editing} onOpenChange={setEditing} title="Edit Tune">
        <p>Body</p>
      </Sheet>
    </>
  )
}

it('returns focus to the row when a long-press menu is cancelled', async () => {
  renderWithProviders(<EditingRow />, { density: 'touch' })
  const row = page.getByRole('row', { name: /Cotton Eyed Joe/ })
  await longPress(row)
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toBeVisible()
  await page.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => page.getByRole('dialog').query()).toBeNull()
  await expect.element(row).toHaveFocus()
})

it('returns focus to the row after a sheet opened from its long-press menu', async () => {
  renderWithProviders(<EditingRow />, { density: 'touch' })
  const row = page.getByRole('row', { name: /Cotton Eyed Joe/ })
  await longPress(row)
  await page.getByRole('menuitem', { name: 'Edit' }).click()
  const sheet = page.getByRole('dialog', { name: 'Edit Tune' })
  await expect.element(sheet).toBeVisible()
  await sheet.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => page.getByRole('dialog').query()).toBeNull()
  await expect.element(row).toHaveFocus()
})

it.each([
  ['leaves Shift+F10 to the browser on a row with no menu', [], false],
  ['takes Shift+F10 on a row with a menu', actions, true],
] as const)('%s', async (_, rowActions, taken) => {
  renderWithProviders(
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="Paddy on the Turnpike"
        title="Paddy on the Turnpike"
        actions={[...rowActions]}
      />
    </RowList>,
    { density: 'pointer' },
  )
  const row = page.getByRole('row', { name: /Paddy on the Turnpike/ })
  await userEvent.keyboard('{Tab}')
  await expect.element(row).toHaveFocus()
  const event = new KeyboardEvent('keydown', {
    key: 'F10',
    shiftKey: true,
    bubbles: true,
    cancelable: true,
  })
  row.element().dispatchEvent(event)
  expect(event.defaultPrevented).toBe(taken)
  if (taken) await expect.element(page.getByRole('menu')).toBeVisible()
})

function SingleList({
  behavior,
  onChange,
}: {
  behavior: 'toggle' | 'replace'
  onChange: (keys: Selection) => void
}) {
  const [selected, setSelected] = useState<Selection>(new Set())
  return (
    <RowList
      label="Tunes"
      selectionMode="single"
      selectionBehavior={behavior}
      disallowEmptySelection
      selectedKeys={selected}
      onSelectionChange={(keys) => {
        setSelected(keys)
        onChange(keys)
      }}
    >
      <Row id="a" textValue="Angeline" title="Angeline" />
      <Row id="b" textValue="Bonaparte" title="Bonaparte" />
    </RowList>
  )
}

it('moves a single selection with the arrows when selection follows focus', async () => {
  const onChange = vi.fn()
  renderWithProviders(<SingleList behavior="replace" onChange={onChange} />)
  await page.getByRole('row', { name: 'Angeline' }).click()
  await expect
    .element(page.getByRole('row', { name: 'Angeline' }))
    .toHaveAttribute('aria-selected', 'true')
  await userEvent.keyboard('{ArrowDown}')
  await expect
    .element(page.getByRole('row', { name: 'Bonaparte' }))
    .toHaveAttribute('aria-selected', 'true')
  await expect
    .element(page.getByRole('row', { name: 'Angeline' }))
    .toHaveAttribute('aria-selected', 'false')
})

it('selects nothing on focus alone when selection toggles', async () => {
  const onChange = vi.fn()
  renderWithProviders(<SingleList behavior="toggle" onChange={onChange} />)
  await userEvent.keyboard('{Tab}')
  await expect.element(page.getByRole('row', { name: 'Angeline' })).toHaveFocus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.element(page.getByRole('row', { name: 'Bonaparte' })).toHaveFocus()
  expect(onChange).not.toHaveBeenCalled()
  await userEvent.keyboard('{Enter}')
  await expect
    .element(page.getByRole('row', { name: 'Bonaparte' }))
    .toHaveAttribute('aria-selected', 'true')
})

it.each(['none', 'single'] as const)(
  'reaches a note between rows by the arrows, but never opens or selects it, in a %s list',
  async (selectionMode) => {
    const onAction = vi.fn()
    const onSelectionChange = vi.fn()
    const onNoteButton = vi.fn()
    renderWithProviders(
      <RowList
        label="Tunes"
        selectionMode={selectionMode}
        selectionBehavior="replace"
        onAction={selectionMode === 'none' ? onAction : undefined}
        onSelectionChange={onSelectionChange}
      >
        <Row id="1" textValue="Angeline" title="Angeline" />
        <RowListNote name="tip" label="A tip">
          {/* A plain <button> never hears Enter on Linux: the row's press handler takes it. */}
          <Button onPress={onNoteButton}>Close note</Button>
        </RowListNote>
        <Row id="2" textValue="Bonaparte" title="Bonaparte" />
      </RowList>,
      { density: 'pointer' },
    )
    await page.getByRole('row', { name: 'A tip' }).click()
    await userEvent.keyboard('{Enter}')
    await userEvent.keyboard('{ArrowRight}')
    await expect.element(page.getByRole('button', { name: 'Close note' })).toHaveFocus()
    await userEvent.keyboard('{Enter}')
    await expect.poll(() => onNoteButton.mock.calls.length).toBe(1)
    expect(onAction).not.toHaveBeenCalled()
    expect(onSelectionChange).not.toHaveBeenCalled()
  },
)

it.each(['none', 'multiple'] as const)(
  'announces a group heading but never opens or selects it, in a %s list',
  async (selectionMode) => {
    const onAction = vi.fn()
    const onSelectionChange = vi.fn()
    renderWithProviders(
      <RowList
        label="Recordings"
        selectionMode={selectionMode}
        onAction={onAction}
        onSelectionChange={onSelectionChange}
      >
        <RowListHeading id="not-linked">Not Linked</RowListHeading>
        <Row id="1" textValue="Angeline" title="Angeline" />
        <Row id="2" textValue="Bonaparte" title="Bonaparte" />
      </RowList>,
      { density: 'pointer' },
    )
    await expect.element(page.getByRole('heading', { name: 'Not Linked' })).toBeVisible()
    await page.getByRole('heading', { name: 'Not Linked' }).click()
    const headingRow = page.getByRole('row', { name: 'Not Linked' })
    expect(headingRow.getByRole('checkbox').elements()).toHaveLength(0)
    expect(headingRow.element().getAttribute('aria-selected')).not.toBe('true')
    await userEvent.keyboard('{Enter}{ }')
    expect(onAction).not.toHaveBeenCalled()
    expect(onSelectionChange).not.toHaveBeenCalled()
  },
)

it("keeps a hovered row's key in view beside its actions", async () => {
  await page.viewport(390, 844)
  renderWithProviders(
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="t"
        title="Billy in the Lowground"
        trailing={<KeyPill value="C" compact />}
        actions={[
          ...actions,
          { id: 'delete', label: 'Delete', icon: Trash2, tone: 'danger', onAction: vi.fn() },
        ]}
      />
    </RowList>,
    { density: 'pointer' },
  )
  const pill = page.getByText('C', { exact: true })
  await expect.element(pill).toBeVisible()
  await userEvent.hover(page.getByRole('row'))
  const edit = page.getByRole('button', { name: 'Edit' })
  await expect.poll(() => Number(getComputedStyle(edit.element().parentElement!).opacity)).toBe(1)
  const onTop = () => {
    const box = pill.element().getBoundingClientRect()
    const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
    return hit !== null && pill.element().contains(hit)
  }
  await expect.poll(onTop).toBe(true)
  // The actions end where the key begins, so they never cover it.
  await expect
    .poll(
      () =>
        edit.element().parentElement!.getBoundingClientRect().right <=
        pill.element().getBoundingClientRect().left + 0.5,
    )
    .toBe(true)
})

it("leaves the actions' faded pad to the row, so only the buttons take a click", async () => {
  await page.viewport(390, 844)
  renderWithProviders(
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="t"
        title="Billy in the Lowground"
        trailing={<KeyPill value="C" compact />}
        actions={actions}
      />
    </RowList>,
    { density: 'pointer' },
  )
  const row = page.getByRole('row')
  await userEvent.hover(row)
  const edit = page.getByRole('button', { name: 'Edit' })
  const strip = () => edit.element().parentElement!
  await expect.poll(() => Number(getComputedStyle(strip()).opacity)).toBe(1)
  const padHit = () => {
    const box = strip().getBoundingClientRect()
    return document.elementFromPoint(box.left + 8, box.top + box.height / 2)
  }
  await expect.poll(() => padHit() !== null && row.element().contains(padHit())).toBe(true)
  await expect.poll(() => strip().contains(padHit())).toBe(false)
  const onEdit = () => {
    const box = edit.element().getBoundingClientRect()
    const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
    return hit !== null && edit.element().contains(hit)
  }
  await expect.poll(onEdit).toBe(true)
})

function pointer(target: Element, type: string, pointerType: 'mouse' | 'touch') {
  const rect = target.getBoundingClientRect()
  target.dispatchEvent(
    new PointerEvent(type, {
      bubbles: true,
      cancelable: true,
      pointerId: 3,
      pointerType,
      isPrimary: true,
      button: 0,
      buttons: type === 'pointerup' ? 0 : 1,
      clientX: rect.left + 10,
      clientY: rect.top + rect.height / 2,
    }),
  )
}

it('marks a pointer row pressed only while it is held', async () => {
  renderWithProviders(
    <RowList label="Tunes" onAction={() => {}}>
      <Row id="1" textValue="Forked Deer" title="Forked Deer" />
    </RowList>,
    { density: 'pointer' },
  )
  const row = page.getByRole('row', { name: 'Forked Deer' })
  await expect.element(row).toBeVisible()
  pointer(row.element(), 'pointerdown', 'mouse')
  await expect.element(row).toHaveAttribute('data-pressed')
  pointer(row.element(), 'pointerup', 'mouse')
  await expect.element(row).not.toHaveAttribute('data-pressed')
})

it('waits a beat before washing a pressed touch row, so a scroll never flashes it', async () => {
  renderWithProviders(
    <RowList label="Tunes" onAction={() => {}}>
      <Row id="1" textValue="Forked Deer" title="Forked Deer" />
    </RowList>,
    { density: 'touch' },
  )
  const row = page.getByRole('row', { name: 'Forked Deer' })
  await expect.element(row).toBeVisible()
  const content = row.element().querySelector<HTMLElement>('[style*="touch-action"]')!
  const tint = () => getComputedStyle(content, '::before')
  expect(Number(tint().opacity)).toBe(0)
  expect(tint().transitionDelay).toBe('0s')
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    pointer(content, 'pointerdown', 'touch')
    await expect.element(row).toHaveAttribute('data-pressed')
    expect(tint().transitionDelay).not.toBe('0s')
    await expect.poll(() => Number(tint().opacity)).toBe(1)
    pointer(content, 'pointerup', 'touch')
    // React Aria ends a touch press on a timeout after the finger lifts.
    vi.runOnlyPendingTimers()
  } finally {
    vi.useRealTimers()
  }
  await expect.element(row).not.toHaveAttribute('data-pressed')
  expect(tint().transitionDelay).toBe('0s')
})

it('shows a disabled action off with its reason, and never runs it', async () => {
  const onAction = vi.fn()
  const off = [{ id: 'delete', label: 'Delete', icon: Trash2, disabled: 'Not Now', onAction }]
  renderWithProviders(
    <RowList label="Tunes">
      <Row id="1" textValue="Arkansas Traveler" title="Arkansas Traveler" actions={off} />
    </RowList>,
    { density: 'pointer' },
  )
  const button = page.getByRole('button', { name: 'Delete' })
  await expect.element(button).toHaveAttribute('aria-disabled', 'true')
  await expect.element(button).toHaveAccessibleDescription('Not Now')
  ;(button.element() as HTMLElement).click()

  await page.getByRole('row', { name: /Arkansas Traveler/ }).click({ button: 'right' })
  const item = page.getByRole('menuitem', { name: /Delete/ })
  await expect.element(item).toHaveAttribute('aria-disabled', 'true')
  await expect.element(item).toHaveTextContent('Not Now')
  expect(onAction).not.toHaveBeenCalled()
})

/** A note's content that grows when pressed, as a tip card does while it enters. */
function GrowingNoteContent() {
  const [tall, setTall] = useState(false)
  return (
    <button type="button" style={{ height: tall ? 120 : 20 }} onClick={() => setTall(true)}>
      Grow
    </button>
  )
}

it.each([
  {
    kind: 'note',
    name: 'A tip',
    item: (
      <RowListNote name="tip" label="A tip">
        <GrowingNoteContent />
      </RowListNote>
    ),
    grow: () => page.getByRole('button', { name: 'Grow' }).click(),
  },
  {
    kind: 'heading',
    name: 'Not Linked',
    item: <RowListHeading id="not-linked">Not Linked</RowListHeading>,
    // A heading's text grows with no render of the list, as a larger text size makes it.
    grow: () => {
      const heading = page.getByRole('heading', { name: 'Not Linked' }).element() as HTMLElement
      heading.style.fontSize = '120px'
    },
  },
])(
  'makes room below a $kind wrapped in a fragment as it grows in a virtualized list',
  async ({ name, item, grow }) => {
    renderWithProviders(
      <RowList label="Tunes" virtualized>
        <Row id="1" textValue="Angeline" title="Angeline" />
        <>{item}</>
        <Row id="2" textValue="Bonaparte" title="Bonaparte" />
      </RowList>,
      { density: 'pointer' },
    )
    const grownRow = page.getByRole('row', { name })
    const below = page.getByRole('row', { name: 'Bonaparte' })
    await expect.element(below).toBeVisible()
    await grow()
    await expect.poll(() => grownRow.element().getBoundingClientRect().height).toBeGreaterThan(100)
    await expect
      .poll(
        () =>
          below.element().getBoundingClientRect().top -
          grownRow.element().getBoundingClientRect().bottom,
      )
      .toBeGreaterThanOrEqual(-1)
  },
)

it.each([
  ['touch', 'from its swipe'],
  ['pointer', 'beside the hover actions'],
] as const)('opens More as a menu of its items on %s, %s', async (density, _where) => {
  const onAction = vi.fn()
  renderWithProviders(
    <RowList label="Tunes">
      <Row
        id="1"
        textValue="Bonaparte's Retreat"
        title="Bonaparte's Retreat"
        actions={actions}
        more={[{ id: 'share', label: 'Share', icon: Trash2, onAction }]}
      />
    </RowList>,
    { density },
  )
  if (density === 'touch') await swipeLeft(page.getByRole('row'), 200)
  else await page.getByRole('row').hover()
  await page.getByRole('button', { name: MORE }).click()
  await page.getByRole('menuitem', { name: 'Share' }).click()
  expect(onAction).toHaveBeenCalledOnce()
})

const REELS = [
  { id: 'a', title: 'Angeline' },
  { id: 'b', title: 'Bonaparte' },
  { id: 'c', title: 'Cluck Old Hen' },
]

/** A list that reports gestures, as a screen with selection has it. */
function SelectableTunes({
  selecting = false,
  selectedKeys,
  open,
  tunes = REELS,
  glyph = true,
  control = false,
  virtualized,
  onRowGesture = () => {},
  onAction,
  onReorder,
}: {
  selecting?: boolean
  selectedKeys?: Selection
  /** The row whose page is open beside the list. */
  open?: string
  tunes?: { id: string; title: string; hasKey?: boolean }[]
  /** Whether the rows have a status glyph; a recording has none. */
  glyph?: boolean
  /** Whether each row ends in a control, as a list's rows do with Play. */
  control?: boolean
  virtualized?: boolean
  onRowGesture?: (gesture: RowGesture) => void
  onAction?: () => void
  onReorder?: () => void
}) {
  return (
    <RowList
      label="Tunes"
      selectionMode={selecting ? 'multiple' : open ? 'single' : 'none'}
      selectedKeys={open && !selecting ? new Set([open]) : selectedKeys}
      onRowGesture={onRowGesture}
      onAction={selecting ? undefined : onAction}
      onReorder={onReorder}
      virtualized={virtualized}
    >
      {tunes.map(({ id, title, hasKey = true }) => (
        <Row
          key={id}
          id={id}
          textValue={title}
          title={title}
          // This status has no icon, so an icon at the row's start is a mark's check.
          leading={glyph && <StatusGlyph status="want_to_learn" />}
          trailing={hasKey && <KeyPill value="C" compact />}
          trailingControl={control && <Button>Play</Button>}
        />
      ))}
    </RowList>
  )
}

const tuneRow = (title: string) => page.getByRole('row', { name: title, exact: true })
const markOf = (title: string) =>
  tuneRow(title).element().querySelector<HTMLElement>('[data-selection-mark]')

/** Browser tests share one pointer, so a hover must not reach the next test. */
const unhoverAfterTest = () => onTestFinished(() => userEvent.unhover(document.body))

it('selects from the checkbox on hover without opening the row', async () => {
  unhoverAfterTest()
  const onRowGesture = vi.fn()
  const onAction = vi.fn()
  renderWithProviders(<SelectableTunes onRowGesture={onRowGesture} onAction={onAction} />, {
    density: 'pointer',
  })
  await tuneRow('Bonaparte').hover()
  await page.elementLocator(markOf('Bonaparte')!).click()
  await expect.poll(() => onRowGesture.mock.calls).toEqual([[{ kind: 'check', id: 'b' }]])
  // The arrow keys go on from the row it selected.
  await expect.element(tuneRow('Bonaparte')).toHaveFocus()
  expect(onAction).not.toHaveBeenCalled()
})

it('keeps the status tooltip under the checkbox', async () => {
  unhoverAfterTest()
  renderWithProviders(<SelectableTunes />, { density: 'pointer' })
  await tuneRow('Bonaparte').getByRole('img').hover()
  await expect.element(page.getByRole('tooltip')).toBeVisible()
})

it('never drags a row by its checkbox', async () => {
  const onReorder = vi.fn()
  renderWithProviders(<SelectableTunes onReorder={onReorder} />, { density: 'pointer' })
  await expect.element(tuneRow('Angeline')).toBeVisible()
  const mark = markOf('Angeline')!
  const box = mark.getBoundingClientRect()
  const at = { x: box.left + 4, y: box.top + 4 }
  const below = { x: at.x, y: at.y + box.height * 2 }
  fire(mark, 'pointerdown', at)
  fire(window, 'pointermove', below)
  expect(document.querySelector('[data-reordering]')).toBeNull()
  fire(window, 'pointerup', below)
  expect(onReorder).not.toHaveBeenCalled()
})

it('shows no checkbox on hover for a row with no glyph', async () => {
  unhoverAfterTest()
  const onRowGesture = vi.fn()
  const onAction = vi.fn()
  renderWithProviders(
    <SelectableTunes glyph={false} onRowGesture={onRowGesture} onAction={onAction} />,
    { density: 'pointer' },
  )
  await tuneRow('Angeline').hover()
  expect(markOf('Angeline')).toBeNull()
  // The row's start still opens it.
  await tuneRow('Angeline').click({ position: { x: 14, y: 14 } })
  await expect.poll(() => onAction.mock.calls.length).toBe(1)
  expect(onRowGesture).not.toHaveBeenCalled()
})

it.each(['touch', 'pointer'] as const)(
  'toggles a row once from its mark while selecting on %s',
  async (density) => {
    unhoverAfterTest()
    const onRowGesture = vi.fn()
    renderWithProviders(<SelectableTunes selecting onRowGesture={onRowGesture} />, { density })
    await expect.element(tuneRow('Bonaparte')).toBeVisible()
    await page.elementLocator(markOf('Bonaparte')!).click()
    await expect.element(tuneRow('Bonaparte')).toHaveAttribute('aria-selected', 'true')
    expect(onRowGesture.mock.calls).toEqual([[{ kind: 'toggle', id: 'b' }]])
  },
)

it.each(['touch', 'pointer'] as const)(
  'draws a check in the mark of a selected row only, on %s',
  async (density) => {
    unhoverAfterTest()
    // With no glyph, the check is the only icon in the mark's area.
    renderWithProviders(<SelectableTunes selecting glyph={false} />, { density })
    const checked = () =>
      REELS.filter(({ title }) => markOf(title)?.querySelector('svg')).map(({ id }) => id)
    await expect.element(tuneRow('Bonaparte')).toBeVisible()
    expect(checked()).toEqual([])
    await tuneRow('Bonaparte').click()
    await expect.poll(checked).toEqual(['b'])
    await tuneRow('Bonaparte').click()
    await expect.poll(checked).toEqual([])
  },
)

/** How opaque an element is drawn, with every box around it counted in. */
function drawnOpacity(element: Element): number {
  let opacity = 1
  for (let at: Element | null = element; at; at = at.parentElement) {
    opacity *= Number(getComputedStyle(at).opacity)
  }
  return opacity
}

it('keeps the check of a selected row as its mark fades, then offers an empty checkbox', async () => {
  unhoverAfterTest()
  const { rerender } = renderWithProviders(
    <SelectableTunes selecting selectedKeys={new Set(['b'])} />,
    { density: 'pointer' },
  )
  const checks = () =>
    [...tuneRow('Bonaparte').element().querySelectorAll('svg')].filter(
      (icon) => drawnOpacity(icon) > 0,
    )
  await expect.poll(() => checks().length).toBe(1)
  rerender(<SelectableTunes open="b" />)
  // Before any frame, so the fade has only begun.
  expect(page.getByRole('grid').element().hasAttribute('aria-multiselectable')).toBe(false)
  expect(checks()).toHaveLength(1)
  await tuneRow('Bonaparte').hover()
  await expect.poll(checks).toEqual([])
})

it.each([
  { density: 'touch', glyph: true },
  { density: 'touch', glyph: false },
  { density: 'pointer', glyph: true },
  { density: 'pointer', glyph: false },
] as const)(
  'gives the mark a full-height target while selecting ($density, glyph $glyph)',
  async ({ density, glyph }) => {
    onTestFinished(() => {
      delete document.documentElement.dataset.textSize
    })
    renderWithProviders(<SelectableTunes selecting glyph={glyph} />, { density })
    await expect.element(tuneRow('Angeline')).toBeVisible()
    for (const textSize of ['compact', 'regular', 'large']) {
      document.documentElement.dataset.textSize = textSize
      const mark = markOf('Angeline')!.getBoundingClientRect()
      const row = tuneRow('Angeline').element().getBoundingClientRect()
      expect(mark.height).toBeCloseTo(row.height, 0)
      if (density === 'touch') expect(mark.width).toBeGreaterThanOrEqual(44)
    }
  },
)

/** Runs `step`, reading `sample` on every frame until the selection motion has had time to end. */
async function sampleFrames<T>(sample: () => T, step: () => void): Promise<T[]> {
  const samples = [sample()]
  step()
  const start = performance.now()
  while (performance.now() - start < 200) {
    await new Promise(requestAnimationFrame)
    samples.push(sample())
  }
  return samples
}

it.each(['touch', 'pointer'] as const)(
  'never moves a row up or down when selecting starts or ends on %s',
  async (density) => {
    const { rerender } = renderWithProviders(<SelectableTunes />, { density })
    await expect.element(tuneRow('Angeline')).toBeVisible()
    const places = () =>
      rowsOf(document.body).map((row) => {
        const { top, height } = row.getBoundingClientRect()
        return { top, height }
      })
    for (const selecting of [true, false]) {
      const samples = await sampleFrames(places, () =>
        rerender(<SelectableTunes selecting={selecting} />),
      )
      for (const sample of samples) expect(sample).toEqual(samples[0])
    }
  },
)

const ROW_ENDS = [
  ['touch', false],
  ['touch', true],
  ['pointer', false],
  ['pointer', true],
] as const

it.each(ROW_ENDS)(
  'never scrolls the page sideways as rows slide on %s, with a control at the end: %s',
  async (density, control) => {
    const list = (selecting: boolean) => (
      <div style={{ overflowY: 'auto' }}>
        <SelectableTunes selecting={selecting} tunes={MANY.slice(0, 3)} control={control} />
      </div>
    )
    const { rerender } = renderWithProviders(list(false), { density })
    await expect.element(tuneRow('Tune 00')).toBeVisible()
    const scroller = scrollerOf(page.getByRole('grid').element())!
    for (const selecting of [true, false]) {
      rerender(list(selecting))
      // Held where a slide starts, the farthest a title gets from its place.
      const slides = scroller.getAnimations({ subtree: true })
      expect(slides.length).toBeGreaterThan(0)
      for (const slide of slides) {
        slide.pause()
        slide.currentTime = 0
      }
      expect(scroller.scrollWidth).toBeLessThanOrEqual(scroller.clientWidth)
      for (const slide of slides) slide.finish()
    }
  },
)

/** Every element a script moved with an animation, from the browser's own calls. */
function watchSlides(): Element[] {
  const slid: Element[] = []
  const animate = Element.prototype.animate
  Element.prototype.animate = function (this: Element, keyframes, options) {
    if ((keyframes as PropertyIndexedKeyframes | null)?.transform) slid.push(this)
    return animate.call(this, keyframes, options)
  }
  onTestFinished(() => {
    Element.prototype.animate = animate
  })
  return slid
}

const MANY = Array.from({ length: 80 }, (_, i) => {
  const title = `Tune ${String(i).padStart(2, '0')}`
  // Half the rows have nothing after the title, so it reaches the row's end.
  return { id: title, title, hasKey: i % 2 === 0 }
})

it.each(ROW_ENDS)(
  'slides a row as selecting starts and ends, never as it scrolls into view, on %s, with a control at the end: %s',
  async (density, control) => {
    const slid = watchSlides()
    const list = (selecting: boolean) => (
      <div style={{ height: 400, overflowY: 'auto' }}>
        <SelectableTunes selecting={selecting} tunes={MANY} control={control} virtualized />
      </div>
    )
    const { rerender } = renderWithProviders(list(true), { density })
    await expect.element(tuneRow('Tune 00')).toBeVisible()
    const scroller = scrollerOf(page.getByRole('grid').element())!
    const rowHeight = tuneRow('Tune 00').element().getBoundingClientRect().height
    for (let row = 4; row <= 40; row += 4) {
      scroller.scrollTop = row * rowHeight
      await new Promise(requestAnimationFrame)
    }
    const shown = tuneRow('Tune 40')
    await expect.element(shown).toBeInTheDocument()
    expect(slid).toEqual([])

    const key = shown.getByText('C', { exact: true }).element()
    /** Whether the title is drawn in the space that keeps it apart from the key. */
    const reachesKey = () => {
      const box = key.getBoundingClientRect()
      const hit = document.elementFromPoint(box.left - 6, box.top + box.height / 2)
      return hit?.closest('[data-row-line]') != null
    }
    for (const selecting of [false, true]) {
      slid.length = 0
      const samples = await sampleFrames(reachesKey, () => rerender(list(selecting)))
      expect(slid.some((part) => shown.element().contains(part))).toBe(true)
      expect(samples).not.toContain(true)
    }
  },
)

it('slides nothing under reduced motion', async () => {
  const slid = watchSlides()
  const list = (selecting: boolean) => (
    <MotionConfig reducedMotion="always">
      <SelectableTunes selecting={selecting} control />
    </MotionConfig>
  )
  const { rerender } = renderWithProviders(list(false), { density: 'pointer' })
  await expect.element(tuneRow('Angeline')).toBeVisible()
  rerender(list(true))
  await expect.poll(() => markOf('Angeline')).not.toBeNull()
  await expect.element(page.getByRole('grid')).toHaveAttribute('aria-multiselectable', 'true')
  expect(slid).toEqual([])
})

it('gives focus on a hidden control to its row as selecting starts', async () => {
  const { rerender } = renderWithProviders(<SelectableTunes control />, { density: 'pointer' })
  await expect.element(tuneRow('Bonaparte')).toBeVisible()
  const control = tuneRow('Bonaparte').getByRole('button', { name: 'Play' })
  ;(control.element() as HTMLElement).focus()
  rerender(<SelectableTunes selecting control />)
  await expect.element(tuneRow('Bonaparte')).toHaveFocus()
})

it.each(['touch', 'pointer'] as const)(
  'shows or hides the mark along with its space under reduced motion on %s',
  async (density) => {
    await emulateReducedMotion()
    const { rerender } = renderWithProviders(<SelectableTunes />, { density })
    await expect.element(tuneRow('Angeline')).toBeVisible()
    const mark = tuneRow('Angeline').element().querySelector('[aria-hidden].border-current')!
    for (const selecting of [true, false]) {
      rerender(<SelectableTunes selecting={selecting} />)
      // Read before any frame, so a fade of any length shows.
      expect(drawnOpacity(mark)).toBe(selecting ? 1 : 0)
    }
  },
)

it('highlights nothing on a right-click on a row that is not selected while selecting', async () => {
  const onContextMenu = vi.fn()
  renderWithProviders(
    <div onContextMenu={onContextMenu}>
      <SelectableTunes selecting />
    </div>,
    { density: 'pointer' },
  )
  await tuneRow('Bonaparte').getByText('Bonaparte').click({ button: 'right' })
  await expect.poll(() => onContextMenu.mock.calls.length).toBe(1)
  expect(getSelection()?.toString()).toBe('')
  expect(page.getByRole('menu').query()).toBeNull()
})

it('wraps a long second line on touch, with none of it cut off', async () => {
  const detail = 'Violin Cross A (AEAE), Banjo Double C (gCGCD), Nothing to play'
  renderWithProviders(
    <div style={{ width: 240 }}>
      <RowList label="Tunes">
        <Row
          id="1"
          textValue="Angeline"
          title="Angeline"
          detail={detail}
          trailing={<KeyPill value="C" compact />}
        />
      </RowList>
    </div>,
    { density: 'touch' },
  )
  const line = page.getByText(detail)
  await expect.element(line).toBeVisible()
  const { scrollWidth, clientWidth } = line.element()
  expect(scrollWidth).toBeLessThanOrEqual(clientWidth)
  const row = page.getByRole('row').element().getBoundingClientRect()
  expect(line.element().getBoundingClientRect().bottom).toBeLessThanOrEqual(row.bottom)
})

it('leaves no gap or overlap in a virtualized list when the mark makes titles wrap', async () => {
  // Each title is one short word longer, so for some the mark's space costs them a line.
  const tunes = Array.from({ length: 12 }, (_, i) => ({
    id: `${i}`,
    title: Array.from({ length: i + 8 }, () => 'reel').join(' '),
  }))
  const { rerender } = renderWithProviders(<SelectableTunes tunes={tunes} virtualized />, {
    density: 'pointer',
  })
  await expect.poll(() => rowsOf(document.body).length).toBe(tunes.length)
  const listHeight = () =>
    rowsOf(document.body).reduce((sum, row) => sum + row.getBoundingClientRect().height, 0)
  const gaps = () => rowGaps().filter((gap) => Math.abs(gap) >= 1)
  await expect.poll(gaps).toEqual([])
  const before = listHeight()
  rerender(<SelectableTunes selecting tunes={tunes} virtualized />)
  await expect.poll(listHeight).toBeGreaterThan(before)
  await expect.poll(gaps).toEqual([])
  rerender(<SelectableTunes tunes={tunes} virtualized />)
  await expect.poll(listHeight).toBe(before)
  await expect.poll(gaps).toEqual([])
})
