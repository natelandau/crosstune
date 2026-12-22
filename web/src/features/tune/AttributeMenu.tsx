import { useState, type ReactElement, type RefObject } from 'react'
import { MODES, STATUSES, TIME_SIGNATURES, type Instrument } from '../../api/vocabulary'
import { GENRES, PART_STRUCTURES, STATUS_LABELS } from '../../constants'
import { isTuningKey, tuningKeyInstrument } from '../../domain/instruments'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import { haptic } from '../../ui/feedback'
import { Menu, type MenuEntry, type MenuTriggerProps } from '../../ui/Menu'
import { useCatalog } from '../catalog/useCatalog'
import { OTHER_GENRE, OTHER_PARTS, OTHER_TYPE } from './attributeCopy'
import { AttributeEditorBody } from './attributeEditors'
import { fieldLabel, isPartModeId, partModeIndex, type AttributeMenuId } from './attributeRows'
import { DETAIL_LABELS } from './detailFields'
import { choices } from './menuChoices'
import { orderedTypes } from './tuneTypes'
import { partModeChanged, valuesFromRows } from './tuneFormValues'
import type { AttributeWrite } from './useAttributeWrite'
import { TuningMenu } from './TuningMenu'
import type { TuneView } from './useTune'

/** The field an Other… item edits in its editor. */
type OtherEditorId = 'tune_type' | 'part_structure' | 'genre'

/**
 * A field's menu behind `trigger`: one tap on a choice saves it, and an Other… item opens the
 * field's editor for a value the list lacks. The property buttons and the Details rows open the
 * same menus.
 * @param played The instruments the musician plays, which decide what a banjo is called.
 * @param triggerRef The trigger's element, which the editor opens from.
 */
export function AttributeMenu({
  id,
  view,
  played,
  write,
  trigger,
  triggerRef,
}: {
  id: AttributeMenuId
  view: TuneView
  played: ReadonlySet<Instrument>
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

  if (isTuningKey(id)) {
    const instrument = tuningKeyInstrument(id)!
    return (
      <TuningMenu
        instrument={instrument}
        played={played}
        tunings={view.tune.tunings}
        onChange={(patch) => write.write({ tuning: { instrument, patch } })}
        trigger={trigger}
        triggerRef={triggerRef}
      />
    )
  }

  // Built only while the menu shows.
  const items = (): MenuEntry[] => {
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
        label={fieldLabel(id)}
        choiceMode={id === 'is_crooked' ? 'multiple' : 'single'}
        trigger={trigger}
        items={items}
        onOpenChange={(open) => {
          if (open) setOpened(true)
        }}
      />
      {editor.editor && (
        <AttributeEditor
          label={fieldLabel(editor.editor.id)}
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
