import { useRef, type ReactNode, type Ref } from 'react'
import { useFrame } from '../platform/frame'
import { AccountButton } from './AccountButton'
import { ColumnTitle, usePaneTitleLine } from './ColumnTitle'
import { usePane, usePinnedBarClearance } from './pane'
import { PaneBar } from './PaneBar'
import { ScreenSyncBadge } from './SyncBadge'
import { InBar } from '../ui/inBar'
import { useScopeShown } from '../ui/ShownScope'

interface RootBarProps {
  title: string
  /** Reaches the screen's one heading, where focus lands when a control holding it leaves. */
  titleRef?: Ref<HTMLHeadingElement>
  actions?: ReactNode
  /** The screen's search field, pinned under the row on the phone. */
  search?: ReactNode
  /** Selection's controls, which replace the row of actions and hide the title line. */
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
  const row = useRef<HTMLDivElement>(null)
  const titleLine = useRef<HTMLDivElement>(null)
  const selecting = selection !== undefined
  // A list hidden under a pushed page reads as scrolled away, so it would come back collapsed.
  const shown = useScopeShown()
  usePinnedBarClearance(bar)
  usePaneTitleLine(titleLine, !selecting && shown, row)
  const collapsed = !selecting && pane?.titleOut === true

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
