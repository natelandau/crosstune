import { useMemo, useState, type ReactNode } from 'react'
import { ErrorLine } from '../ErrorLine'
import { ROW_BOX } from '../RowList'
import type { StoredValues } from './AttributeEditor'
import { AttributeMenuRow, type RowMenu } from './AttributeMenuRow'
import {
  AttributeRowButton,
  AttributeRowEditor,
  type RowKeyPill,
  type RowLink,
} from './AttributeRowEditor'

export interface AttributeCardRow {
  id: string
  label: string
  /** Null when there is no value, so the row shows the empty text. */
  text: string | null
  /**
   * Runs on press in place of opening an editor from `editorFor`, for a row whose editor the page
   * shows itself.
   */
  onPress?: () => void
  /** Ends the row with a chevron, for a row that opens somewhere else. */
  chevron?: boolean
  /** Runs as a press on the row begins, such as to start loading the editor's controls. */
  onPressStart?: () => void
  /** Shows the value as one capsule per name in place of `text`. */
  names?: readonly string[]
  /** The value as a screen reader should say it, where `text` reads wrongly aloud. */
  spokenText?: string
  /** Shows a key as its pill in place of `text`. */
  keyPill?: RowKeyPill
  /** A web address the row opens from a button of its own. */
  link?: RowLink
}

/**
 * The attributes of one page, as one outlined box of rows. A row opens an editor in a popover
 * or a menu from `menuFor`, or runs its own `onPress`.
 */
export function AttributesCard<R extends AttributeCardRow, P extends object>({
  rows,
  emptyText,
  wraps,
  stored,
  onCommit,
  editorFor,
  menuFor,
  error,
  rowButtonRef,
  footer,
}: {
  rows: R[]
  /** What a row with no value says. */
  emptyText: string
  /** The rows wrap a long value onto more lines rather than cutting it short. */
  wraps?: boolean
  /** The values an edit is compared with, so an edit that changes none of them writes nothing. */
  stored: StoredValues<P>
  onCommit: (patch: P) => void
  /** The body of the editor a row opens. */
  editorFor: (row: R) => ReactNode
  /** The menu of a row that opens one rather than an editor. */
  menuFor?: (row: R) => RowMenu | undefined
  /** Why the last write from a row was refused. */
  error?: string | null
  /**
   * Each row's button as it mounts and leaves, for a page that moves focus to a row. Pass a
   * stable callback, so the rows keep their buttons attached across renders.
   */
  rowButtonRef?: (id: string, button: HTMLButtonElement | null) => void
  /** The box's last row, after the attribute rows, such as one that adds an attribute. */
  footer?: ReactNode
}) {
  const [openId, setOpenId] = useState<string | null>(null)
  // One callback per row, so React never detaches and reattaches a row's button on a render.
  const rowIds = rows.map((row) => row.id).join('\n')
  const buttonRefs = useMemo(
    () =>
      new Map(
        rowIds
          .split('\n')
          .map((id) => [id, (button: HTMLButtonElement | null) => rowButtonRef?.(id, button)]),
      ),
    [rowIds, rowButtonRef],
  )

  const renderRow = (row: R) => {
    const face = {
      label: row.label,
      text: row.text,
      emptyText,
      variant: 'grouped' as const,
      wraps,
      chevron: row.chevron,
      names: row.names,
      spokenText: row.spokenText,
      keyPill: row.keyPill,
      link: row.link,
    }
    const buttonRef = buttonRefs.get(row.id)
    const menu = menuFor?.(row)
    if (menu) {
      return <AttributeMenuRow key={row.id} {...face} buttonRef={buttonRef} menu={menu} />
    }
    if (!row.onPress) {
      return (
        <AttributeRowEditor
          key={row.id}
          {...face}
          buttonRef={buttonRef}
          isOpen={openId === row.id}
          onOpen={() => setOpenId(row.id)}
          onPressStart={row.onPressStart}
          editor={{
            onOpenChange: (next) => {
              if (!next) setOpenId(null)
            },
            stored,
            onCommit,
          }}
        >
          {editorFor(row)}
        </AttributeRowEditor>
      )
    }
    return <AttributeRowButton key={row.id} {...face} ref={buttonRef} onPress={row.onPress} />
  }

  return (
    <div>
      {/* Outlined with no fill, since a gray fill marks only a place to type. Clipped, so a
          row's tint never crosses the outline. */}
      <div className={`${ROW_BOX} flex flex-col overflow-hidden`}>
        {rows.map(renderRow)}
        {footer}
      </div>
      <ErrorLine error={error ?? null} place="field" />
    </div>
  )
}
