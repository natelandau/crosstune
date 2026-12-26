import { ArrowDown, ArrowUp } from 'lucide-react'
import type { ReactElement, ReactNode } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import type { MenuTriggerProps } from './Menu'
import { PRESS, TINT_HOVER } from './press'

export interface ListSort {
  /** The current sort's name, shown beside the arrow. */
  label: string
  ascending: boolean
  /** The button's accessible name, with the direction in words. */
  spoken: string
  /** Wraps the sort button in the menu it opens, such as `(trigger) => <Menu trigger={trigger} ... />`. */
  menu: (trigger: ReactElement<MenuTriggerProps>) => ReactElement
}

/** The count of what a screen shows, leading, and its sort or another control, trailing. */
export function ListHeader({
  count,
  sort,
  trailing,
}: {
  count: string
  sort?: ListSort
  /** Takes the sort's place on a view with no order, such as a map. */
  trailing?: ReactNode
}) {
  return (
    <div className="flex min-h-(--target) items-center justify-between gap-3 px-4">
      <p className="t-secondary t-num text-secondary">{count}</p>
      {sort && <SortControl sort={sort} />}
      {trailing}
    </div>
  )
}

function SortControl({ sort }: { sort: ListSort }) {
  const Arrow = sort.ascending ? ArrowUp : ArrowDown
  const button = (
    <AriaButton
      aria-label={sort.spoken}
      className={`t-secondary text-primary inline-flex min-h-(--size-regular) items-center gap-1 rounded-(--radius-capsule) px-2 ${PRESS} ${TINT_HOVER}`}
    >
      {sort.label}
      <Arrow className="size-4" aria-hidden />
    </AriaButton>
  )
  return sort.menu(button)
}
