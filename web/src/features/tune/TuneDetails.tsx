import { Plus } from 'lucide-react'
import { useRef, useState } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { isTuningKey, tuningKeyInstrument } from '../../domain/instruments'
import { useFrame } from '../../platform/frame'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import { AttributeMenuRow } from '../../ui/attributes/AttributeMenuRow'
import {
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
import { useAddDetailFocus, useAddEditorFrame } from '../../ui/attributes/useAddDetailFocus'
import { ADD_DETAIL, ADD_VALUE, DETAILS_SECTION } from './attributeCopy'
import { AttributeMenu } from './AttributeMenu'
import { AttributeEditorBody, editorPreload } from './attributeEditors'
import {
  addableDetails,
  attributeLabel,
  fieldLabel,
  detailRows,
  isSetWhenAdded,
  SET_WHEN_ADDED,
  type AddableId,
  type AttributeRow,
  type EditorId,
} from './attributeRows'
import { valuesFromRows } from './tuneFormValues'
import { TuningEditor } from './TuningMenu'
import { addedDetailRow } from './tuningRows'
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
  const played = new Set(instruments)
  const rows = detailRows(view, played)
  const addable = addableDetails(view, instruments)
  const [openId, setOpenId] = useState<AttributeRow['id'] | null>(null)
  const adding = useClosingEditor<AddableId & EditorId>()
  const stored = valuesFromRows(view.tune, view.userTune)
  const addTrigger = useRef<HTMLButtonElement>(null)
  const focus = useAddDetailFocus<AttributeRow['id']>({
    addTrigger,
    shownRows: rows.map((row) => row.id).join(),
    addedRow: addedDetailRow,
    // With every field set, nothing offers a cleared one, so the status row takes focus.
    fallback: (rowButton) => rowButton('status'),
  })

  const addMenu = (
    <Menu
      label={ADD_DETAIL}
      trigger={<Button ref={addTrigger} variant="text" icon={Plus} label={ADD_DETAIL} />}
      items={addable.map((id) => ({
        id,
        label: attributeLabel(id, played),
        onAction: () => {
          if (isSetWhenAdded(id)) {
            write.write(SET_WHEN_ADDED[id])
            focus.focusAdded(id)
            return
          }
          focus.beginAdd()
          adding.open(id)
        },
      }))}
    />
  )
  // Some editors save without a commit, such as Key's grid, so any write marks the field added.
  const addWrite: AttributeWrite = {
    ...write,
    write: (patch) => {
      if (adding.editor) focus.markAdded(adding.editor.id)
      write.write(patch)
    },
  }
  const addingId = adding.editor?.id
  const addEditorFrame = useAddEditorFrame(addTrigger, adding, focus)
  const addEditor =
    addingId &&
    (isTuningKey(addingId) ? (
      <TuningEditor
        key={addingId}
        instrument={tuningKeyInstrument(addingId)!}
        played={played}
        tunings={view.tune.tunings}
        onChange={(patch) =>
          addWrite.write({ tuning: { instrument: tuningKeyInstrument(addingId)!, patch } })
        }
        {...addEditorFrame}
      />
    ) : (
      <AttributeEditor
        label={fieldLabel(addingId)}
        stored={stored}
        onCommit={addWrite.write}
        {...addEditorFrame}
      >
        <AttributeEditorBody key={addingId} id={addingId} view={view} write={addWrite} />
      </AttributeEditor>
    ))
  const variant: AttributeRowVariant = box ? 'grouped' : 'stacked'
  const rowRef = (id: AttributeRow['id']) => (button: HTMLButtonElement | null) =>
    focus.rowButtonRef(id, button)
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
                  <AttributeMenuRow
                    label={row.label}
                    text={row.text}
                    emptyText={ADD_VALUE}
                    variant={variant}
                    wraps
                    buttonRef={rowRef(row.id)}
                    menu={(anchor) => (
                      <AttributeMenu
                        id={row.menu}
                        view={view}
                        played={played}
                        write={write}
                        {...anchor}
                      />
                    )}
                  />
                ) : (
                  <AttributeRowEditor
                    label={row.label}
                    text={row.text}
                    names={row.names}
                    spokenText={row.spokenText}
                    keyPill={row.keyPill}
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
