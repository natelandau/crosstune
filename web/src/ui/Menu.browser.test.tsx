import { Ellipsis, Pencil, Trash2, TriangleAlert } from 'lucide-react'
import { StrictMode, useState } from 'react'
import { page, userEvent } from 'vitest/browser'
import { expect, it, vi } from 'vitest'
import { act } from '@testing-library/react'
import { pressPage } from '../test/pressPage'
import { renderWithProviders } from '../test/render'
import { elementStill } from '../test/stillPoll'
import { Button } from './Button'
import { IconButton } from './IconButton'
import { CANCEL, DELETE, useConfirm, type ConfirmOptions } from './Confirm'
import { BACK } from './confirmCopy'
import { Menu, MenuAtPoint } from './Menu'
import { StatusGlyph } from './StatusGlyph'
import { STATUS_LABELS } from '../constants'
import { MORE_ACTIONS } from './menuCopy'

function MoreMenu({ onEdit = () => {} }: { onEdit?: () => void }) {
  return (
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[
        { id: 'edit', label: 'Edit', icon: Pencil, onAction: onEdit },
        { id: 'archive', label: 'Archive', icon: TriangleAlert, tone: 'warning', onAction() {} },
      ]}
      destructive={[{ id: 'delete', label: 'Delete', icon: Trash2, onAction() {} }]}
    />
  )
}

it('puts a destructive item last, after a separator', async () => {
  renderWithProviders(<MoreMenu />, { density: 'pointer' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: 'Delete' })).toBeVisible()
  const items = page.getByRole('menuitem').elements()
  expect(items.map((e) => e.textContent)).toEqual(['Edit', 'Archive', 'Delete'])
  expect(page.getByRole('separator').elements()).toHaveLength(1)
})

it('runs a pointer item and closes the popover', async () => {
  const onEdit = vi.fn()
  renderWithProviders(<MoreMenu onEdit={onEdit} />, { density: 'pointer' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: 'Edit' }).click()
  await expect.poll(() => onEdit).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('menu').query()).toBeNull()
})

it('opens an action sheet with Cancel on touch and runs an item', async () => {
  const onEdit = vi.fn()
  renderWithProviders(<MoreMenu onEdit={onEdit} />, { density: 'touch' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('dialog', { name: MORE_ACTIONS })).toBeVisible()
  await expect.element(page.getByRole('button', { name: CANCEL })).toBeVisible()
  expect(page.getByRole('separator').elements()).toHaveLength(1)
  await page.getByRole('menuitem', { name: 'Edit' }).click()
  await expect.poll(() => onEdit).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('dialog').query()).toBeNull()
})

it('closes the touch action sheet from Cancel without running anything', async () => {
  const onEdit = vi.fn()
  renderWithProviders(<MoreMenu onEdit={onEdit} />, { density: 'touch' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => page.getByRole('dialog').query()).toBeNull()
  expect(onEdit).not.toHaveBeenCalled()
})

it('names a group of choices by its header', async () => {
  renderWithProviders(
    <Menu
      label="Column"
      choiceMode="single"
      trigger={<Button label="Column" />}
      items={[
        { id: 'a', label: 'Violin', header: 'Suggested', checked: false, onAction() {} },
        { id: 'b', label: 'Notes', header: 'Others', checked: true, onAction() {} },
      ]}
    />,
  )
  await page.getByRole('button', { name: 'Column' }).click()
  const others = page.getByRole('group', { name: 'Others' })
  await expect.element(others.getByRole('menuitemradio', { name: 'Notes' })).toBeVisible()
  expect(others.getByRole('menuitemradio').elements()).toHaveLength(1)
})

function SubmenuMenu({ onPick }: { onPick: () => void }) {
  return (
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[
        { id: 'edit', label: 'Edit', onAction() {} },
        {
          id: 'move',
          label: 'Move',
          separatorBefore: true,
          submenu: { label: 'Move', items: [{ id: 'top', label: 'Top', onAction: onPick }] },
        },
      ]}
    />
  )
}

it('opens a pointer submenu from the keyboard and runs its item', async () => {
  const onPick = vi.fn()
  renderWithProviders(<SubmenuMenu onPick={onPick} />, { density: 'pointer' })
  await userEvent.keyboard('{Tab}{Enter}')
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.element(page.getByRole('menuitem', { name: 'Move' })).toHaveFocus()
  await userEvent.keyboard('{ArrowRight}')
  await expect.element(page.getByRole('menuitem', { name: 'Top' })).toHaveFocus()
  await userEvent.keyboard('{Enter}')
  await expect.poll(() => onPick).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('menu').query()).toBeNull()
})

it('opens a submenu in a menu at a point, and closes one level at a time', async () => {
  const onPick = vi.fn()
  function Host() {
    const [at, setAt] = useState<{ x: number; y: number } | null>(null)
    return (
      <>
        <Button label="Open" onPress={() => setAt({ x: 100, y: 100 })} />
        <MenuAtPoint
          label={MORE_ACTIONS}
          at={at}
          onClose={() => setAt(null)}
          entries={[
            {
              id: 'move',
              label: 'Move',
              submenu: { label: 'Move', items: [{ id: 'top', label: 'Top', onAction: onPick }] },
            },
          ]}
        />
      </>
    )
  }
  renderWithProviders(<Host />, { density: 'pointer' })
  const move = page.getByRole('menuitem', { name: 'Move' })
  const top = page.getByRole('menuitem', { name: 'Top' })
  await page.getByRole('button', { name: 'Open' }).click()
  await expect.element(move).toHaveFocus()
  for (const key of ['{ArrowLeft}', '{Escape}']) {
    await userEvent.keyboard('{ArrowRight}')
    await expect.element(top).toHaveFocus()
    await userEvent.keyboard(key)
    await expect.element(top).not.toBeInTheDocument()
    await expect.element(move).toHaveFocus()
  }
  await userEvent.keyboard('{Escape}')
  await expect.element(move).not.toBeInTheDocument()

  await page.getByRole('button', { name: 'Open' }).click()
  await move.click()
  await top.click()
  expect(onPick).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('menu').query()).toBeNull()
})

it('leaves focus on the hovered item of a pointer submenu with a chosen item', async () => {
  renderWithProviders(
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[
        { id: 'edit', label: 'Edit', onAction() {} },
        {
          id: 'move',
          label: 'Move',
          submenu: {
            label: 'Move',
            choiceMode: 'single',
            items: [
              { id: 'a', label: 'Choice A', checked: false, onAction() {} },
              { id: 'b', label: 'Choice B', checked: true, onAction() {} },
            ],
          },
        },
      ]}
    />,
    { density: 'pointer' },
  )
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await userEvent.hover(page.getByRole('menuitem', { name: 'Move' }))
  const hovered = page.getByRole('menuitemradio', { name: 'Choice A' })
  await userEvent.hover(hovered)
  await expect.element(hovered).toHaveFocus()
})

it('shows a touch submenu in place of the action sheet, with Back', async () => {
  const onPick = vi.fn()
  renderWithProviders(<SubmenuMenu onPick={onPick} />, { density: 'touch' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: 'Move' }).click()
  await expect.element(page.getByRole('dialog', { name: 'Move' })).toBeVisible()
  await page.getByRole('button', { name: BACK }).click()
  await expect.element(page.getByRole('dialog', { name: MORE_ACTIONS })).toBeVisible()
  await page.getByRole('menuitem', { name: 'Move' }).click()
  await page.getByRole('menuitem', { name: 'Top' }).click()
  await expect.poll(() => onPick).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('dialog').query()).toBeNull()
})

const OPTIONS: ConfirmOptions = {
  title: 'Delete "Soldier\'s Joy"?',
  message: 'This removes its links and list entries.',
  action: DELETE,
}

function ConfirmButton({
  onAnswer,
  options = OPTIONS,
}: {
  onAnswer: (ok: boolean) => void
  options?: ConfirmOptions
}) {
  const confirm = useConfirm()
  return <Button label="Ask" onPress={() => void confirm(options).then(onAnswer)} />
}

it.each(['touch', 'pointer'] as const)(
  'confirm resolves false from Cancel on %s',
  async (density) => {
    const onAnswer = vi.fn()
    renderWithProviders(<ConfirmButton onAnswer={onAnswer} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
    await page.getByRole('button', { name: CANCEL }).click()
    await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(false)
    await expect.poll(() => page.getByText(OPTIONS.message).query()).toBeNull()
  },
)

it.each(['touch', 'pointer'] as const)(
  'confirm resolves true only from the named action on %s',
  async (density) => {
    const onAnswer = vi.fn()
    renderWithProviders(<ConfirmButton onAnswer={onAnswer} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await page.getByRole('button', { name: DELETE }).click()
    await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(true)
  },
)

it.each(['touch', 'pointer'] as const)(
  'confirm resolves false from Escape on %s',
  async (density) => {
    const onAnswer = vi.fn()
    renderWithProviders(<ConfirmButton onAnswer={onAnswer} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(false)
  },
)

it('confirm is an alert dialog on pointer', async () => {
  renderWithProviders(<ConfirmButton onAnswer={() => {}} />, { density: 'pointer' })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByRole('alertdialog', { name: OPTIONS.title })).toBeVisible()
  await page.getByRole('button', { name: CANCEL }).click()
})

it('confirm declines a second question while one is open', async () => {
  const first = vi.fn()
  const second = vi.fn()
  function Twice() {
    const confirm = useConfirm()
    return (
      <>
        <Button label="First" onPress={() => void confirm(OPTIONS).then(first)} />
        <Button label="Second" onPress={() => void confirm(OPTIONS).then(second)} />
      </>
    )
  }
  renderWithProviders(<Twice />, { density: 'pointer' })
  await page.getByRole('button', { name: 'First' }).click()
  await expect.element(page.getByRole('alertdialog')).toBeVisible()
  // The open dialog makes the page inert to a real click, so the test clicks the button itself.
  ;(
    page.getByRole('button', { name: 'Second', includeHidden: true }).element() as HTMLElement
  ).click()
  await expect.poll(() => second).toHaveBeenCalledExactlyOnceWith(false)
  expect(first).not.toHaveBeenCalled()
  await page.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => first).toHaveBeenCalledExactlyOnceWith(false)
})

it.each(['touch', 'pointer'] as const)(
  'confirm describes the dialog by its message on %s',
  async (density) => {
    renderWithProviders(<ConfirmButton onAnswer={() => {}} />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    const dialog = page.getByRole(density === 'pointer' ? 'alertdialog' : 'dialog', {
      name: OPTIONS.title,
    })
    await expect.element(dialog).toHaveAccessibleDescription(OPTIONS.message)
    await page.getByRole('button', { name: CANCEL }).click()
  },
)

it.each(['touch', 'pointer'] as const)(
  'confirm answers no when its asker unmounts on %s',
  async (density) => {
    const onAnswer = vi.fn()
    function Host() {
      const [shown, setShown] = useState(true)
      return (
        <>
          <Button label="Remove asker" onPress={() => setShown(false)} />
          {shown && <ConfirmButton onAnswer={onAnswer} />}
        </>
      )
    }
    renderWithProviders(<Host />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
    // The open dialog makes the page inert to a real click, so the test clicks the button itself.
    ;(
      page
        .getByRole('button', { name: 'Remove asker', includeHidden: true })
        .element() as HTMLElement
    ).click()
    await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(false)
    await expect.poll(() => page.getByText(OPTIONS.message).query()).toBeNull()
  },
)

it.each(['touch', 'pointer'] as const)(
  'confirm withdraws the open question after a declined repeat call, on %s',
  async (density) => {
    const first = vi.fn()
    const second = vi.fn()
    function Host() {
      const [shown, setShown] = useState(true)
      const confirm = useConfirm()
      return (
        <>
          <Button label="Remove asker" onPress={() => setShown(false)} />
          <Button label="Again" onPress={() => void confirm(OPTIONS).then(second)} />
          {shown && <ConfirmButton onAnswer={first} />}
        </>
      )
    }
    renderWithProviders(<Host />, { density })
    await page.getByRole('button', { name: 'Ask' }).click()
    await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
    const press = (name: string) =>
      (page.getByRole('button', { name, includeHidden: true }).element() as HTMLElement).click()
    // The open dialog makes the page inert to a real click, so the test clicks the buttons itself.
    press('Again')
    await expect.poll(() => second).toHaveBeenCalledExactlyOnceWith(false)
    press('Remove asker')
    await expect.poll(() => first).toHaveBeenCalledExactlyOnceWith(false)
    await expect.poll(() => page.getByText(OPTIONS.message).query()).toBeNull()
  },
)

it('confirm leaves a question owned by another caller open when a caller leaves', async () => {
  const answerB = vi.fn()
  function Host() {
    const [shownA, setShownA] = useState(true)
    return (
      <>
        <Button label="Remove A" onPress={() => setShownA(false)} />
        {shownA && <ConfirmButton onAnswer={() => {}} />}
        <AskerB />
      </>
    )
  }
  function AskerB() {
    const confirm = useConfirm()
    return <Button label="Ask B" onPress={() => void confirm(OPTIONS).then(answerB)} />
  }
  renderWithProviders(<Host />, { density: 'pointer' })
  // A asks and is answered, so its token is stale by the time it leaves.
  await page.getByRole('button', { name: 'Ask', exact: true }).click()
  await page.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => page.getByText(OPTIONS.message).query()).toBeNull()
  await page.getByRole('button', { name: 'Ask B' }).click()
  await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
  ;(
    page.getByRole('button', { name: 'Remove A', includeHidden: true }).element() as HTMLElement
  ).click()
  await expect.element(page.getByText(OPTIONS.message)).toBeVisible()
  expect(answerB).not.toHaveBeenCalled()
  await page.getByRole('button', { name: CANCEL }).click()
  await expect.poll(() => answerB).toHaveBeenCalledExactlyOnceWith(false)
})

it('returns focus to the trigger when the pointer menu closes', async () => {
  renderWithProviders(<MoreMenu />, { density: 'pointer' })
  const trigger = page.getByRole('button', { name: MORE_ACTIONS })
  await trigger.click()
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
  await userEvent.keyboard('{Escape}')
  await expect.poll(() => page.getByRole('menu').query()).toBeNull()
  await expect.element(trigger).toHaveFocus()
})

it('moves between pointer menu items with the arrow keys', async () => {
  renderWithProviders(<MoreMenu />, { density: 'pointer' })
  await userEvent.keyboard('{Tab}{Enter}')
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
  await userEvent.keyboard('{ArrowDown}')
  await expect.element(page.getByRole('menuitem', { name: 'Archive' })).toHaveFocus()
  await userEvent.keyboard('{ArrowUp}')
  await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
  await userEvent.keyboard('{Escape}')
})

it('confirm puts focus on Cancel when the alert opens', async () => {
  renderWithProviders(<ConfirmButton onAnswer={() => {}} />, { density: 'pointer' })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByRole('button', { name: CANCEL })).toHaveFocus()
  await page.getByRole('button', { name: CANCEL }).click()
})

it('confirm resolves false from a backdrop click on pointer', async () => {
  const onAnswer = vi.fn()
  renderWithProviders(<ConfirmButton onAnswer={onAnswer} />, { density: 'pointer' })
  await page.getByRole('button', { name: 'Ask' }).click()
  await expect.element(page.getByRole('alertdialog')).toBeVisible()
  await pressPage({ position: { x: 10, y: 10 } })
  await expect.poll(() => onAnswer).toHaveBeenCalledExactlyOnceWith(false)
  await expect.poll(() => page.getByRole('alertdialog').query()).toBeNull()
})

it('tells assistive tech the touch trigger opens a sheet, and whether it is open', async () => {
  renderWithProviders(<MoreMenu />, { density: 'touch' })
  const trigger = page.getByRole('button', { name: MORE_ACTIONS })
  await expect.element(trigger).toHaveAttribute('aria-haspopup', 'dialog')
  await expect.element(trigger).toHaveAttribute('aria-expanded', 'false')
  await trigger.click()
  await expect.element(page.getByRole('dialog', { name: MORE_ACTIONS })).toBeVisible()
  await expect
    .element(page.getByRole('button', { name: MORE_ACTIONS, includeHidden: true }))
    .toHaveAttribute('aria-expanded', 'true')
  await page.getByRole('button', { name: CANCEL }).click()
})

it('describes an item under its label', async () => {
  renderWithProviders(
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[{ id: 'a', label: 'Learning', description: '3 tunes', onAction() {} }]}
    />,
  )
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  const item = page.getByRole('menuitem', { name: 'Learning', exact: true })
  await expect.element(item).toHaveAccessibleDescription('3 tunes')
})

it.each([
  ['single', 'menuitemradio'],
  ['multiple', 'menuitemcheckbox'],
] as const)('marks %s choices as %s and still runs them', async (choiceMode, role) => {
  const onB = vi.fn()
  renderWithProviders(
    <Menu
      label={MORE_ACTIONS}
      choiceMode={choiceMode}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[
        { id: 'plain', label: 'Plain', icon: Pencil, onAction() {} },
        { id: 'a', label: 'Choice A', checked: true, onAction() {} },
        { id: 'b', label: 'Choice B', checked: false, onAction: onB },
      ]}
    />,
  )
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menuitem', { name: 'Plain' })).toBeVisible()
  await expect
    .element(page.getByRole(role, { name: 'Choice A' }))
    .toHaveAttribute('aria-checked', 'true')
  await expect
    .element(page.getByRole(role, { name: 'Choice B' }))
    .toHaveAttribute('aria-checked', 'false')
  await page.getByRole(role, { name: 'Choice B' }).click()
  await expect.poll(() => onB).toHaveBeenCalledOnce()
  await expect.poll(() => page.getByRole('menu').query()).toBeNull()
})

it.each(['touch', 'pointer'] as const)(
  'focuses the chosen item of a single choice on open on %s',
  async (density) => {
    renderWithProviders(
      <Menu
        label={MORE_ACTIONS}
        choiceMode="single"
        trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
        items={[
          { id: 'a', label: 'Choice A', checked: false, onAction() {} },
          { id: 'b', label: 'Choice B', checked: true, onAction() {} },
          { id: 'c', label: 'Choice C', checked: false, onAction() {} },
        ]}
      />,
      { density },
    )
    await page.getByRole('button', { name: MORE_ACTIONS }).click()
    await expect.element(page.getByRole('menuitemradio', { name: 'Choice B' })).toHaveFocus()
    await userEvent.keyboard('{ArrowDown}')
    await expect.element(page.getByRole('menuitemradio', { name: 'Choice C' })).toHaveFocus()
    await userEvent.keyboard('{Escape}')
    await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
    await page.getByRole('button', { name: MORE_ACTIONS }).click()
    await expect.element(page.getByRole('menuitemradio', { name: 'Choice B' })).toHaveFocus()
  },
)

it.each(['touch', 'pointer'] as const)(
  'leaves focus be when the chosen item changes while open on %s',
  async (density) => {
    const menu = (chosen: string) => (
      <Menu
        label={MORE_ACTIONS}
        choiceMode="single"
        trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
        items={['a', 'b', 'c'].map((id) => ({
          id,
          label: `Choice ${id.toUpperCase()}`,
          checked: id === chosen,
          onAction() {},
        }))}
      />
    )
    const { rerender } = renderWithProviders(menu('b'), { density })
    await page.getByRole('button', { name: MORE_ACTIONS }).click()
    const choice = (name: string) => page.getByRole('menuitemradio', { name })
    await expect.element(choice('Choice B')).toHaveFocus()
    rerender(menu('a'))
    await expect.element(choice('Choice A')).toHaveAttribute('aria-checked', 'true')
    await userEvent.keyboard('{ArrowDown}')
    await expect.element(choice('Choice C')).toHaveFocus()
    await userEvent.keyboard('{ArrowUp}')
    await expect.element(choice('Choice B')).toHaveFocus()
  },
)

it('shows a disabled item without running it', async () => {
  const onAction = vi.fn()
  renderWithProviders(
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton label={MORE_ACTIONS} icon={Ellipsis} />}
      items={[
        { id: 'off', label: 'Off', description: 'Not yet.', disabled: true, onAction },
        { id: 'on', label: 'On', onAction() {} },
      ]}
    />,
  )
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  const off = page.getByRole('menuitem', { name: 'Off' })
  await expect.element(off).toHaveAttribute('aria-disabled', 'true')
  await off.click({ force: true })
  await expect.element(page.getByRole('menu')).toBeVisible()
  expect(onAction).not.toHaveBeenCalled()
})

it('names a menu by its own label, not by its trigger', async () => {
  renderWithProviders(
    <Menu
      label="Sort"
      trigger={<Button label="Sort by Title, A to Z" />}
      items={[{ id: 'title', label: 'Title', icon: Pencil, onAction() {} }]}
    />,
  )
  await page.getByRole('button', { name: 'Sort by Title, A to Z' }).click()
  await expect.element(page.getByRole('menu', { name: 'Sort', exact: true })).toBeVisible()
})

const TIPPED = [
  ['an icon button', () => <IconButton label="Add Tune" icon={Pencil} />, 'Add Tune'],
  ['a status glyph', () => <StatusGlyph status="known" />, STATUS_LABELS.known],
] as const

it.each(TIPPED)(
  'closes on one Escape though the tooltip of %s comes due under the resting pointer',
  async (_, tipped, name) => {
    function Host({ at }: { at: { x: number; y: number } | null }) {
      return (
        <>
          {tipped()}
          <MenuAtPoint
            label={MORE_ACTIONS}
            at={at}
            onClose={() => rerender(<Host at={null} />)}
            entries={[{ id: 'edit', label: 'Edit', icon: Pencil, onAction() {} }]}
          />
        </>
      )
    }
    const { rerender } = renderWithProviders(<Host at={null} />, { density: 'pointer' })
    const target = page.getByRole(name === 'Add Tune' ? 'button' : 'img', { name })
    const menu = page.getByRole('menu', { name: MORE_ACTIONS })
    await expect.element(target).toBeVisible()
    // React Aria shows no hover tooltip until the page has seen a pointer move, which the
    // first hover supplies.
    await userEvent.hover(target)
    await userEvent.unhover(target)
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    try {
      await userEvent.hover(target)
      rerender(<Host at={{ x: 200, y: 200 }} />)
      await elementStill(menu).toBeVisible()
      act(() => vi.advanceTimersByTime(2000))
    } finally {
      vi.useRealTimers()
    }
    await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
    await userEvent.keyboard('{Escape}')
    await expect.element(menu).not.toBeInTheDocument()
  },
)

it.each(['pointer', 'touch'] as const)(
  'reports a menu closed once, after it has left the page, on %s',
  async (density) => {
    const menu = page.getByRole('menu', { name: MORE_ACTIONS })
    // Whether the menu was still on the page at each report.
    const reports: boolean[] = []
    function Host() {
      const [at, setAt] = useState<{ x: number; y: number } | null>(null)
      return (
        <>
          <Button label="Open" onPress={() => setAt({ x: 200, y: 200 })} />
          <MenuAtPoint
            label={MORE_ACTIONS}
            at={at}
            onClose={() => setAt(null)}
            onClosed={() => reports.push(menu.query() !== null)}
            entries={[{ id: 'edit', label: 'Edit', icon: Pencil, onAction() {} }]}
          />
        </>
      )
    }
    renderWithProviders(
      <StrictMode>
        <Host />
      </StrictMode>,
      { density },
    )
    await page.getByRole('button', { name: 'Open' }).click()
    await expect.element(page.getByRole('menuitem', { name: 'Edit' })).toHaveFocus()
    expect(reports).toEqual([])
    await page.getByRole('menuitem', { name: 'Edit' }).click()
    await expect.element(menu).not.toBeInTheDocument()
    await expect.poll(() => reports).toEqual([false])
  },
)

const menuSurface = () => page.getByRole('menu').element().closest<HTMLElement>('.popover-surface')!

/** Fires a key on the element as the browser would, landing before any frame can run. */
async function press(element: Element, key: string) {
  element.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }))
  element.dispatchEvent(new KeyboardEvent('keyup', { key, bubbles: true, cancelable: true }))
  await Promise.resolve()
}

it('scales a closing menu back out and lets a press through it while it goes', async () => {
  renderWithProviders(<MoreMenu />, { density: 'pointer' })
  await page.getByRole('button', { name: MORE_ACTIONS }).click()
  await expect.element(page.getByRole('menu')).toBeVisible()
  await expect.poll(() => menuSurface().hasAttribute('data-entering')).toBe(false)
  const surface = menuSurface()
  await press(page.getByRole('menu').element(), 'Escape')
  expect(surface.hasAttribute('data-exiting')).toBe(true)
  expect(getComputedStyle(surface).pointerEvents).toBe('none')
  await expect.element(page.getByRole('menu')).not.toBeInTheDocument()
})
