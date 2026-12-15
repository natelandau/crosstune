import { Plus } from 'lucide-react'
import { useRef, useState } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { tuningKeyInstrument } from '../../domain/instruments'
import { useFrame } from '../../platform/frame'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import {
  AttributeRowButton,
  AttributeRowEditor,
  type AttributeRowVariant,
} from '../../ui/attributes/AttributeRowEditor'
import { Button } from '../../ui/Button'
import { ErrorLine } from '../../ui/ErrorLine'
import { TEXT_BUTTON_ROW } from '../../ui/form/FieldRow'
import { GrowingList } from '../../ui/GrowingList'
import { Menu } from '../../ui/Menu'
import { PageSection } from '../../ui/PageSection'
import { INHERIT_CORNERS } from '../../ui/form/Group'
import { ROW_BOX } from '../../ui/RowList'
import { useFocusAfterOverlay } from '../../ui/useFocusAfterOverlay'
import { ADD_DETAIL, ADD_VALUE, DETAILS_SECTION } from './attributeCopy'
import { AttributeMenu } from './AttributeMenu'
import { AttributeEditorBody, editorPreload } from './attributeEditors'
import {
  addableDetails,
  attributeLabel,
  detailRows,
  isSetWhenAdded,
  SET_WHEN_ADDED,
  type AddableId,
  type AttributeRow,
  type EditorId,
} from './attributeRows'
import { valuesFromRows } from './tuneFormValues'
import { useAttributeWrite, type AttributeWrite } from './useAttributeWrite'
import type { TuneView } from './useTune'

/** The phone frame's rows. Unclipped, unlike a row list's box, so a row's focus ring shows. */
const BOX = `${ROW_BOX} flex flex-col`

/** The outlined grid of label over value that wider frames show. */
const GRID =
  'border-default grid grid-cols-[repeat(auto-fill,minmax(min(12rem,100%),1fr))] gap-1 rounded-(--radius) border p-1'

/**
 * A tune's Details: every field that holds a value, then Add Detail…, which opens a menu of the
 * empty ones. A row of a field a menu picks opens that menu; each other row opens that field's
 * editor. A menu item opens its field's editor, except Crooked, which it turns on. A field added
 * from the menu takes focus on its new row.
 * @param instruments The instruments the musician plays, whose empty tunings Add Detail… offers.
 */
export function TuneDetails({
  view,
  instruments,
}: {
  view: TuneView
  instruments: readonly Instrument[]
}) {
  const write = useAttributeWrite(view.tune.id)
  const box = useFrame() === 'phone'
  const rows = detailRows(view)
  const addable = addableDetails(view, instruments)
  const [openId, setOpenId] = useState<AttributeRow['id'] | null>(null)
  const adding = useClosingEditor<AddableId & EditorId>()
  const addTrigger = useRef<HTMLButtonElement>(null)
  // Set as the editor of a field added from the menu saves, so its new row takes focus.
  const added = useRef<EditorId | null>(null)
  const [focusRow, setFocusRow] = useState<AttributeRow['id'] | null>(null)
  const rowButtons = useRef(new Map<AttributeRow['id'], HTMLButtonElement>())
  const shownRows = rows.map((row) => row.id).join()
  // Waits for the new row, which arrives with the write, and for the closing editor, which hands
  // focus back to its trigger on its own. A tuning editor that saved only a capo adds the capo's
  // row instead.
  const addedRowButton = (id: AttributeRow['id']) => {
    const instrument = tuningKeyInstrument(id)
    return (
      rowButtons.current.get(id) ??
      (instrument ? rowButtons.current.get(`capo:${instrument}`) : undefined)
    )
  }
  useFocusAfterOverlay(
    () => (focusRow === null ? null : addedRowButton(focusRow)),
    focusRow !== null,
    () => setFocusRow(null),
    shownRows,
  )
  const stored = valuesFromRows(view.tune, view.userTune)
  // Clearing a field takes its row away, often with focus on it or on its open editor, which
  // the browser then drops to the page. Focus moves to Add Detail…, or to the status row when
  // every field is set, as nothing then offers the cleared one. A row button only swapping its ref stays on the page, and keeps focus.
  const [focusAdd, setFocusAdd] = useState(false)
  const keepFocusAfterRowGone = (button: HTMLButtonElement) => {
    const focused = document.activeElement
    if (!focused || focused === document.body) return
    queueMicrotask(() => {
      if (!button.isConnected && !focused.isConnected) setFocusAdd(true)
    })
  }
  useFocusAfterOverlay(
    () => addTrigger.current ?? rowButtons.current.get('status'),
    focusAdd,
    () => setFocusAdd(false),
  )

  const addMenu = (
    <Menu
      label={ADD_DETAIL}
      trigger={<Button ref={addTrigger} variant="text" icon={Plus} label={ADD_DETAIL} />}
      items={addable.map((id) => ({
        id,
        label: attributeLabel(id),
        onAction: () => {
          added.current = null
          if (isSetWhenAdded(id)) {
            write.write(SET_WHEN_ADDED[id])
            setFocusRow(id)
            return
          }
          setFocusRow(null)
          adding.open(id)
        },
      }))}
    />
  )
  // Some editors save without a commit, such as Key's grid, so any write marks the field added.
  const addWrite: AttributeWrite = {
    ...write,
    write: (patch) => {
      if (adding.editor) added.current = adding.editor.id
      write.write(patch)
    },
  }
  const addEditor = adding.editor && (
    <AttributeEditor
      label={attributeLabel(adding.editor.id)}
      triggerRef={addTrigger}
      isOpen={adding.editor.open}
      onOpenChange={adding.onOpenChange}
      onClosed={() => {
        adding.onClosed()
        setFocusRow(added.current)
        added.current = null
      }}
      stored={stored}
      onCommit={addWrite.write}
    >
      <AttributeEditorBody
        key={adding.editor.id}
        id={adding.editor.id}
        view={view}
        write={addWrite}
      />
    </AttributeEditor>
  )
  const variant: AttributeRowVariant = box ? 'grouped' : 'stacked'
  const rowRef = (id: AttributeRow['id']) => (button: HTMLButtonElement | null) => {
    if (button) {
      rowButtons.current.set(id, button)
      return
    }
    const gone = rowButtons.current.get(id)
    rowButtons.current.delete(id)
    if (gone) keepFocusAfterRowGone(gone)
  }
  return (
    <>
      <PageSection title={DETAILS_SECTION}>
        <div className={box ? BOX : GRID}>
          {/* Each new row opens its space. In the box, the first and last rows keep its
              corners through the `contents` wrapper. */}
          <GrowingList itemClassName={box ? INHERIT_CORNERS : undefined}>
            {rows.map((row) => (
              <div key={row.id} className={box ? `contents ${INHERIT_CORNERS}` : 'contents'}>
                {row.kind === 'menu' ? (
                  <MenuRow
                    row={row}
                    variant={variant}
                    view={view}
                    write={write}
                    buttonRef={rowRef(row.id)}
                  />
                ) : (
                  <AttributeRowEditor
                    label={row.label}
                    text={row.text}
                    emptyText={ADD_VALUE}
                    variant={variant}
                    wraps
                    buttonRef={rowRef(row.id)}
                    isOpen={openId === row.id}
                    onOpen={() => setOpenId(row.id)}
                    onPressStart={editorPreload(row.id)}
                    editor={{
                      onOpenChange: (open) => {
                        if (!open) setOpenId((now) => (now === row.id ? null : now))
                      },
                      stored,
                      onCommit: write.write,
                    }}
                  >
                    <AttributeEditorBody id={row.id} view={view} write={write} />
                  </AttributeRowEditor>
                )}
              </div>
            ))}
          </GrowingList>
          {/* Kept while an editor it opened shows, since that editor is anchored on it. An
              editor that saves and stays open, such as Key's, can add the last empty field. */}
          {(addable.length > 0 || adding.editor) && (
            <div className={box ? TEXT_BUTTON_ROW : 'flex items-center px-1'}>{addMenu}</div>
          )}
        </div>
      </PageSection>
      {addEditor}
      <ErrorLine error={write.error} place="inline" />
    </>
  )
}

/** A row of a property button's value, which opens that button's menu. */
function MenuRow({
  row,
  variant,
  view,
  write,
  buttonRef,
}: {
  row: Extract<AttributeRow, { kind: 'menu' }>
  variant: AttributeRowVariant
  view: TuneView
  write: AttributeWrite
  buttonRef: (button: HTMLButtonElement | null) => void
}) {
  const trigger = useRef<HTMLButtonElement | null>(null)
  return (
    <AttributeMenu
      id={row.menu}
      view={view}
      write={write}
      triggerRef={trigger}
      trigger={
        <AttributeRowButton
          ref={(button) => {
            trigger.current = button
            buttonRef(button)
          }}
          label={row.label}
          text={row.text}
          emptyText={ADD_VALUE}
          variant={variant}
          wraps
        />
      }
    />
  )
}
