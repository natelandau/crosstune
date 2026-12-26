import { useRef, type ReactNode, type Ref } from 'react'
import { createPortal } from 'react-dom'
import { useFrame } from '../platform/frame'
import { AccountButton } from './AccountButton'
import { ColumnTitle, usePaneTitleLine } from './ColumnTitle'
import { usePane } from './pane'
import { PaneBar } from './PaneBar'
import { ScreenSyncBadge } from './SyncBadge'
import { InBar } from '../ui/inBar'
import { useScopeShown } from '../ui/ShownScope'

interface RootBarProps {
  title: string
  /** Reaches the screen's one heading, where focus lands when a control holding it leaves. */
  titleRef?: Ref<HTMLHeadingElement>
  /** On the phone, puts the title small in the row at all times, with no large title line. */
  smallTitle?: boolean
  /**
   * On the phone, takes the actions and the account button in place of the row, such as over a map
   * beside the column. The small title then pins alone, and the search field scrolls under it.
   */
  toolbar?: HTMLElement | null
  /** On the phone, whether something else has the column, which leaves only the `toolbar` in view. */
  isCovered?: boolean
  actions?: ReactNode
  /** The screen's search field, pinned under the row on the phone. */
  search?: ReactNode
  /** Selection's controls, which replace the row of actions. */
  selection?: ReactNode
}

/**
 * A destination root's top: its title, its actions, and on the phone the account button. Split
 * and wide keep the pane bar over the column title. The phone pins a row of the actions and the
 * account button, puts the large title on its own line under it, and pins the search field under
 * the row once the title has scrolled away, when the row shows the title small. A screen with
 * `smallTitle` has the title in the row from the start.
 */
export function RootBar(props: RootBarProps) {
  const { title, titleRef, actions, search, selection } = props
  const phone = useFrame() === 'phone'
  if (phone) {
    return <PhoneRootBar {...props} />
  }
  return (
    <>
      {selection ?? <PaneBar title={title} trailing={actions} />}
      <ColumnTitle title={title} titleRef={titleRef} />
      {search && <div className="px-4 pb-2">{search}</div>}
    </>
  )
}

function PhoneRootBar({
  title,
  titleRef,
  smallTitle = false,
  toolbar = null,
  isCovered = false,
  actions,
  search,
  selection,
}: RootBarProps) {
  const pane = usePane()
  const row = useRef<HTMLDivElement>(null)
  const titleLine = useRef<HTMLDivElement>(null)
  const selecting = selection !== undefined
  // A list hidden under a pushed page reads as scrolled away, so it would come back collapsed.
  const shown = useScopeShown()
  const pinsSearch = search !== undefined && toolbar === null
  const barRef = isCovered ? undefined : pane?.barRef
  // Selection replaces the row, so the title goes back to its own line. With a toolbar the title
  // had no line, and one now would move the rows.
  const hasTitleLine = toolbar === null && (!smallTitle || selecting)
  const hasTitleInRow = !hasTitleLine && !selecting && !isCovered
  usePaneTitleLine(titleLine, hasTitleLine && !selecting && shown, row)
  const collapsed = !hasTitleLine || (!selecting && pane?.titleOut === true)

  const buttons = (
    <InBar value>
      {actions && <div className="flex shrink-0 items-center gap-1">{actions}</div>}
      <AccountButton />
    </InBar>
  )

  // `contents`, so the row and the search field each pin against the whole scroll and the title
  // line between them scrolls under the row.
  return (
    <div data-root-bar data-collapsed={collapsed} className="contents">
      {toolbar && !selecting && createPortal(buttons, toolbar)}
      {!hasTitleLine && !hasTitleInRow && (
        <h1 ref={titleRef} className="sr-only">
          {title}
        </h1>
      )}
      <div
        ref={pinsSearch ? undefined : barRef}
        hidden={isCovered}
        className="bg-page sticky top-0 z-10"
      >
        {selection ?? (
          <div ref={row} data-root-row className="flex h-11 items-center gap-1 ps-4 pe-2">
            <div
              className={`flex min-w-0 flex-1 items-center gap-2 transition-opacity duration-(--dur-short) ease-(--ease) ${collapsed ? 'opacity-100' : 'opacity-0'}`}
            >
              {hasTitleInRow ? (
                <h1 ref={titleRef} className="t-heading min-w-0 truncate">
                  {title}
                </h1>
              ) : (
                // Hidden from assistive technology: the h1 outside the row is the title.
                <span aria-hidden className="t-heading min-w-0 truncate">
                  {title}
                </span>
              )}
              {collapsed && <ScreenSyncBadge />}
            </div>
            {!toolbar && buttons}
          </div>
        )}
      </div>
      {hasTitleLine && (
        <div ref={titleLine} className="flex min-w-0 items-center gap-2 px-4 pt-0.5 pb-2.5">
          <h1 ref={titleRef} className="t-screen-title min-w-0 truncate">
            {title}
          </h1>
          {!collapsed && <ScreenSyncBadge />}
        </div>
      )}
      {search && (
        <div
          ref={pinsSearch ? barRef : undefined}
          data-root-search
          hidden={isCovered}
          // Under the title's row a focus ring needs room at the top, or the row covers it.
          className={`bg-page px-4 ${pinsSearch ? 'sticky top-11 z-10 pb-2' : 'py-1'}`}
        >
          {search}
        </div>
      )}
    </div>
  )
}
