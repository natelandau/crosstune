import { useState, type ReactElement, type RefObject } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { CAPO_FRETS, CAPO_INSTRUMENTS, TUNINGS } from '../../constants'
import { tuningEntry, tuningLabel, type TuningPatch } from '../../domain/instruments'
import {
  AttributeEditor,
  useAttributeEdit,
  useEnterKey,
  type AttributeEditorFrame,
} from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import { Group } from '../../ui/form/Group'
import { Menu, type MenuEntry, type MenuTriggerProps } from '../../ui/Menu'
import { CAPO_MENU, OTHER_TUNING } from './attributeCopy'
import { choices } from './menuChoices'
import { TuningRows } from './tuneFieldRows'
import { tuningPatchOf, tuningValuesFrom, type TuningValues } from './tuneFormValues'

function tuningItems(
  instrument: Instrument,
  tunings: unknown,
  onChange: (patch: TuningPatch) => void,
  openOther: () => void,
): MenuEntry[] {
  const entry = tuningValuesFrom(tuningEntry(tunings, instrument))
  // Only the picked part, so the other keeps whatever is stored when the write lands.
  const save = (values: Partial<TuningValues>) => onChange(tuningPatchOf(values))
  const items: MenuEntry[] = [
    ...choices(entry.tuning, TUNINGS[instrument], (tuning) => save({ tuning })),
    { id: 'other', label: OTHER_TUNING, onAction: openOther },
  ]
  // A capo stored on an instrument that takes none still shows, so its row can clear it. It
  // offers only None there, as a save drops any fret on such an instrument.
  const takesCapo = CAPO_INSTRUMENTS[instrument]
  if (!takesCapo && entry.capo === '') return items
  return [
    ...items,
    {
      id: 'capo',
      label: CAPO_MENU,
      separatorBefore: true,
      submenu: {
        label: CAPO_MENU,
        choiceMode: 'single',
        items: choices(entry.capo, takesCapo ? CAPO_FRETS : [], (capo) => save({ capo })),
      },
    },
  ]
}

/**
 * One instrument's tuning menu behind `trigger`: one tap on a choice saves it, and Other
 * Tuning… opens the editor for a tuning the list lacks.
 * @param played The instruments the musician plays, which decide what a banjo is called.
 * @param triggerRef The trigger's element, which the editor opens from.
 */
export function TuningMenu({
  instrument,
  played,
  tunings,
  onChange,
  trigger,
  triggerRef,
}: {
  instrument: Instrument
  played: ReadonlySet<Instrument>
  tunings: unknown
  onChange: (patch: TuningPatch) => void
  trigger: ReactElement<MenuTriggerProps>
  triggerRef: RefObject<HTMLElement | null>
}) {
  const editor = useClosingEditor<'other'>()
  return (
    <>
      <Menu
        label={tuningLabel(instrument, played)}
        choiceMode="single"
        trigger={trigger}
        // Built only while the menu shows.
        items={() => tuningItems(instrument, tunings, onChange, () => editor.open('other'))}
      />
      {editor.editor && (
        <TuningEditor
          instrument={instrument}
          played={played}
          tunings={tunings}
          onChange={onChange}
          triggerRef={triggerRef}
          isOpen={editor.editor.open}
          onOpenChange={editor.onOpenChange}
          onClosed={editor.onClosed}
        />
      )}
    </>
  )
}

/** The editor of one instrument's tuning and capo, saving only that instrument's entry. */
export function TuningEditor({
  instrument,
  played,
  tunings,
  onChange,
  ...frame
}: {
  instrument: Instrument
  played: ReadonlySet<Instrument>
  tunings: unknown
  onChange: (patch: TuningPatch) => void
} & Pick<AttributeEditorFrame, 'triggerRef' | 'isOpen' | 'onOpenChange' | 'onClosed'>) {
  return (
    <AttributeEditor
      {...frame}
      label={tuningLabel(instrument, played)}
      stored={tuningEntry(tunings, instrument)}
      onCommit={onChange}
    >
      <TuningEditorBody
        instrument={instrument}
        played={played}
        tunings={tunings}
        onChange={onChange}
      />
    </AttributeEditor>
  )
}

/**
 * A pick saves and closes, except on an instrument that takes a capo, whose editor writes the
 * pick and stays open for the capo, as Key stays open for the modes. Every change is reported as
 * the draft a dismissal saves. A patch names only the unsaved parts, so a part a sync changes
 * while the editor is open is kept.
 */
function TuningEditorBody({
  instrument,
  played,
  tunings,
  onChange,
}: {
  instrument: Instrument
  played: ReadonlySet<Instrument>
  tunings: unknown
  onChange: (patch: TuningPatch) => void
}) {
  const edit = useAttributeEdit<TuningPatch>()
  const stored = tuningValuesFrom(tuningEntry(tunings, instrument))
  // `changes` are still to be saved. `written` are saved, and show only until the stored entry
  // moves from `over`, so the field never flashes its old value while the write lands.
  const [changes, setChanges] = useState<Partial<TuningValues>>({})
  const [written, setWritten] = useState<{
    values: Partial<TuningValues>
    over: TuningValues
  } | null>(null)
  if (written && (stored.tuning !== written.over.tuning || stored.capo !== written.over.capo)) {
    setWritten(null)
  }
  const entry = { ...stored, ...written?.values, ...changes }
  useEnterKey()
  const change = (values: Partial<TuningValues>) => {
    const next = { ...changes, ...values }
    setChanges(next)
    const patch = tuningPatchOf(next)
    edit.onDraft(patch)
    return patch
  }
  const write = (tuning: string) => {
    onChange(change({ tuning }))
    setWritten({ values: { ...written?.values, ...changes, tuning }, over: stored })
    setChanges({})
    edit.onDraft(null)
  }
  return (
    <Group>
      <TuningRows
        instrument={instrument}
        played={played}
        entry={entry}
        autoFocus
        onChange={change}
        onPickTuning={(tuning) => {
          if (CAPO_INSTRUMENTS[instrument]) write(tuning)
          else edit.done(change({ tuning }))
        }}
      />
    </Group>
  )
}
