import { useState, type ReactElement, type RefObject } from 'react'
import { MODES, STATUSES, TIME_SIGNATURES, type Instrument } from '../../api/vocabulary'
import {
  CAPO_FRETS,
  CAPO_INSTRUMENTS,
  GENRES,
  PART_STRUCTURES,
  STATUS_LABELS,
  TUNINGS,
} from '../../constants'
import { isTuningKey, tuningKeyInstrument, type TuningKey } from '../../domain/instruments'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import { haptic } from '../../ui/feedback'
import { Menu, type MenuEntry, type MenuTriggerProps } from '../../ui/Menu'
import { useCatalog } from '../catalog/useCatalog'
import {
  CAPO_MENU,
  NONE_CHOICE,
  OTHER_GENRE,
  OTHER_PARTS,
  OTHER_TUNING,
  OTHER_TYPE,
} from './attributeCopy'
import { AttributeEditorBody } from './attributeEditors'
import { attributeLabel, isPartModeId, partModeIndex, type AttributeMenuId } from './attributeRows'
import { DETAIL_LABELS } from './detailFields'
import { orderedTypes } from './tuneTypes'
import {
  partModeChanged,
  tuningValuesOf,
  valuesFromRows,
  type TuneFormValues,
  type TuningValues,
} from './tuneFormValues'
import type { AttributeWrite } from './useAttributeWrite'
import type { TuneView } from './useTune'

/** The field an Other… item edits in its editor. */
type OtherEditorId = 'tune_type' | 'part_structure' | 'genre' | TuningKey

/**
 * A choice per value in `values`, after None, which clears the field. The stored value carries
 * the check; one not in the list leaves every choice unchecked.
 * @param options.label Each value's label, the value itself when left out.
 * @param options.withNone False for a field that always holds a value, which has no None.
 */
function choices<V extends string>(
  current: string,
  values: readonly V[],
  pick: (value: V | '') => void,
  {
    label = (value: V) => value,
    withNone = true,
  }: { label?: (value: V) => string; withNone?: boolean } = {},
): MenuEntry[] {
  const choice = (id: string, text: string, value: V | ''): MenuEntry => ({
    id,
    label: text,
    checked: current === value,
    onAction: () => {
      if (current === value) return
      haptic()
      pick(value)
    },
  })
  return [
    ...(withNone ? [choice('none', NONE_CHOICE, '')] : []),
    ...values.map((value) => choice(`choice:${value}`, label(value), value)),
  ]
}

function tuningItems(
  instrument: Instrument,
  values: TuneFormValues,
  write: AttributeWrite,
  openOther: () => void,
): MenuEntry[] {
  const entry = tuningValuesOf(values.tunings, instrument)
  // Only the picked part, so the other keeps whatever is stored when the write lands.
  const save = (patch: Partial<TuningValues>) => write.write({ tunings: { [instrument]: patch } })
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
 * A field's menu behind `trigger`: one tap on a choice saves it, and an Other… item opens the
 * field's editor for a value the list lacks. The property buttons and the Details rows open the
 * same menus.
 * @param triggerRef The trigger's element, which the editor opens from.
 */
export function AttributeMenu({
  id,
  view,
  write,
  trigger,
  triggerRef,
}: {
  id: AttributeMenuId
  view: TuneView
  write: AttributeWrite
  trigger: ReactElement<MenuTriggerProps>
  triggerRef: RefObject<HTMLElement | null>
}) {
  // Read only once the type menu first opens, and kept after, so a menu that never opens
  // reads nothing.
  const [opened, setOpened] = useState(false)
  const catalog = useCatalog(id === 'tune_type' && opened)
  const editor = useClosingEditor<OtherEditorId>()
  const openEditor = (editorId: OtherEditorId) => () => editor.open(editorId)
  const values = valuesFromRows(view.tune, view.userTune)

  // Built only while the menu shows.
  const items = (): MenuEntry[] => {
    if (isTuningKey(id)) return tuningItems(tuningKeyInstrument(id)!, values, write, openEditor(id))
    if (isPartModeId(id)) {
      const index = partModeIndex(id)
      return choices(values.modes[index] ?? '', MODES, (mode) =>
        write.write({ modes: partModeChanged(values.modes, index, mode) }),
      )
    }
    switch (id) {
      case 'status':
        return choices(values.status, STATUSES, (status) => status && write.write({ status }), {
          label: (status) => STATUS_LABELS[status],
          withNone: false,
        })
      case 'is_crooked':
        return [
          {
            id: 'crooked',
            label: DETAIL_LABELS.is_crooked,
            checked: values.is_crooked,
            onAction: () => {
              haptic()
              write.write({ is_crooked: !values.is_crooked })
            },
          },
        ]
      case 'part_structure':
        return [
          ...choices(values.part_structure, PART_STRUCTURES, (part_structure) =>
            write.write({ part_structure }),
          ),
          { id: 'other', label: OTHER_PARTS, onAction: openEditor('part_structure') },
        ]
      case 'tune_type':
        return [
          ...choices(values.tune_type, orderedTypes(values.genre, catalog ?? []), (tune_type) =>
            write.write({ tune_type }),
          ),
          { id: 'other', label: OTHER_TYPE, onAction: openEditor('tune_type') },
        ]
      case 'time_signature':
        // An unknown stored value leaves None unchecked, so None still clears it.
        return choices(
          values.unknown_time_signature ?? values.time_signature,
          TIME_SIGNATURES,
          (time_signature) => write.write({ time_signature }),
        )
      case 'genre':
        return [
          ...choices(values.genre, GENRES, (genre) => write.write({ genre })),
          { id: 'other', label: OTHER_GENRE, onAction: openEditor('genre') },
        ]
    }
  }

  return (
    <>
      <Menu
        label={attributeLabel(id)}
        choiceMode={id === 'is_crooked' ? 'multiple' : 'single'}
        trigger={trigger}
        items={items}
        onOpenChange={(open) => {
          if (open) setOpened(true)
        }}
      />
      {editor.editor && (
        <AttributeEditor
          label={attributeLabel(editor.editor.id)}
          triggerRef={triggerRef}
          isOpen={editor.editor.open}
          onOpenChange={editor.onOpenChange}
          onClosed={editor.onClosed}
          stored={values}
          onCommit={write.write}
        >
          <AttributeEditorBody
            key={editor.editor.id}
            id={editor.editor.id}
            view={view}
            write={write}
          />
        </AttributeEditor>
      )}
    </>
  )
}
