import { useLayoutEffect, useRef, useState, type ReactNode, type Ref } from 'react'
import { useFrame } from '../platform/frame'
import { AccountButton } from './AccountButton'
import { ColumnTitle } from './ColumnTitle'
import { usePane, usePinnedBarClearance } from './pane'
import { PaneBar } from './PaneBar'
import { ScreenSyncBadge } from './SyncBadge'
import { InBar } from '../ui/inBar'

interface RootBarProps {
  title: string
  /** Reaches the screen's one heading, where focus lands when a control holding it leaves. */
  titleRef?: Ref<HTMLHeadingElement>
  actions?: ReactNode
  /** The screen's search field, pinned under the row on the phone. */
  search?: ReactNode
  /** Selection's controls, which take the place of the title row and the actions. */
  selection?: ReactNode
}

/**
 * A destination root's top: its title, its actions, and on the phone the account button. Split
 * and wide keep the pane bar over the column title. The phone pins a row of the actions and the
 * account button, puts the large title on its own line under it, and pins the search field under
 * the row once the title has scrolled away, when the row shows the title small.
 */
export function RootBar({ title, titleRef, actions, search, selection }: RootBarProps) {
  const phone = useFrame() === 'phone'
  if (phone) {
    return (
      <PhoneRootBar
        title={title}
        titleRef={titleRef}
        actions={actions}
        search={search}
        selection={selection}
      />
    )
  }
  return (
    <>
      {selection ?? <PaneBar title={title} trailing={actions} />}
      <ColumnTitle title={title} titleRef={titleRef} />
      {search && <div className="px-4 pb-2">{search}</div>}
    </>
  )
}

function PhoneRootBar({ title, titleRef, actions, search, selection }: RootBarProps) {
  const pane = usePane()
  const bar = pane?.bar
  const setTitleOut = pane?.setTitleOut
  const row = useRef<HTMLDivElement>(null)
  const titleLine = useRef<HTMLDivElement>(null)
  const [collapsed, setCollapsed] = useState(false)
  const selecting = selection !== undefined
  usePinnedBarClearance(bar)

  // The title line is the only place the title shows, so no other bar repeats it.
  useLayoutEffect(() => {
    if (!setTitleOut) return
    setTitleOut(false)
    return () => setTitleOut(null)
  }, [setTitleOut])

  // Read before paint as well as on scroll, so a pane that opens scrolled starts collapsed.
  useLayoutEffect(() => {
    const pinned = row.current
    const line = titleLine.current
    const root = pinned?.closest<HTMLElement>('[data-pane-scroller]')
    if (!root || !pinned || !line) return
    const update = () =>
      setCollapsed(line.getBoundingClientRect().bottom <= pinned.getBoundingClientRect().bottom)
    update()
    root.addEventListener('scroll', update, { passive: true })
    return () => root.removeEventListener('scroll', update)
  }, [selecting])

  // `contents`, so the row and the search field each pin against the whole scroll and the title
  // line between them scrolls under the row.
  return (
    <div data-root-bar data-collapsed={collapsed} className="contents">
      <div ref={search ? undefined : bar} className="bg-page sticky top-0 z-10">
        {selection ?? (
          <div ref={row} data-root-row className="flex h-11 items-center gap-1 ps-4 pe-2">
            <div
              className={`flex min-w-0 flex-1 items-center gap-2 transition-opacity duration-(--dur-short) ease-(--ease) ${collapsed ? 'opacity-100' : 'opacity-0'}`}
            >
              {/* Hidden from assistive technology: the h1 under the row is the title. */}
              <span aria-hidden className="t-heading min-w-0 truncate">
                {title}
              </span>
              {collapsed && <ScreenSyncBadge />}
            </div>
            <InBar value>
              {actions && <div className="flex shrink-0 items-center gap-1">{actions}</div>}
              <AccountButton />
            </InBar>
          </div>
        )}
      </div>
      {!selecting && (
        <div ref={titleLine} className="flex min-w-0 items-center gap-2 px-4 pt-0.5 pb-2.5">
          <h1 ref={titleRef} className="t-screen-title min-w-0 truncate">
            {title}
          </h1>
          {!collapsed && <ScreenSyncBadge />}
        </div>
      )}
      {search && (
        <div ref={bar} data-root-search className="bg-page sticky top-11 z-10 px-4 pb-2">
          {search}
        </div>
      )}
    </div>
  )
}
