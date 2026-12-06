import { render } from '@testing-library/react'
import { useState } from 'react'
import { expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { PageDots } from './PageDots'

const PAGES = ['one', 'two', 'three'] as const
const label = (shown: string) => `Page ${PAGES.indexOf(shown as (typeof PAGES)[number]) + 1}`

function Dots({ parentKeys }: { parentKeys: string[] }) {
  const [current, setCurrent] = useState<(typeof PAGES)[number]>('one')
  return (
    <div onKeyDown={(event) => parentKeys.push(event.key)}>
      <button type="button">Before</button>
      <PageDots pages={PAGES} current={current} label={label} onShow={setCurrent} />
      <button type="button">After</button>
    </div>
  )
}

const dot = (n: number) => page.getByRole('button', { name: `Page ${n}` })

it('takes one tab stop, moves focus with the arrows, and shows the focused page on Enter', async () => {
  const parentKeys: string[] = []
  render(<Dots parentKeys={parentKeys} />)
  await page.getByRole('button', { name: 'Before' }).click()
  await userEvent.keyboard('{Tab}')
  await expect.element(dot(1)).toHaveFocus()
  await userEvent.keyboard('{Tab}')
  await expect.element(page.getByRole('button', { name: 'After' })).toHaveFocus()
  await userEvent.keyboard('{Shift>}{Tab}{/Shift}')
  await expect.element(dot(1)).toHaveFocus()

  await userEvent.keyboard('{ArrowRight}')
  await expect.element(dot(2)).toHaveFocus()
  await expect.element(dot(1)).toHaveAttribute('aria-current', 'true')
  expect(parentKeys).not.toContain('ArrowRight')

  await userEvent.keyboard('{Enter}')
  await expect.element(dot(2)).toHaveAttribute('aria-current', 'true')
  await expect.element(dot(1)).not.toHaveAttribute('aria-current')
})
