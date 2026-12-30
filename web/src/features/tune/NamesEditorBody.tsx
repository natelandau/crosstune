import { useMemo, useState } from 'react'
import { useAttributeEdit } from '../../ui/attributes/AttributeEditor'
import { AttributeRowEditor } from '../../ui/attributes/AttributeRowEditor'
import { NOT_SET } from '../../ui/fieldCopy'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { NameListField, type NameRenamed } from '../names/NameListField'
import { PLAYERS_LABEL } from '../recordings/recordingsCopy'
import { DETAIL_LABELS, NAMES_VALUE, TRADITIONAL } from './detailFields'

/** A tune's names field: Composer or Learned From. */
type NamesAttribute = keyof typeof NAMES_VALUE

/** Any names field: a tune's Composer or Learned From, or a recording's Players. */
type NamesEditorField = NamesAttribute | 'players'

/** The stored list each names field edits. */
const LIST_KEYS = { ...NAMES_VALUE, players: 'player_names' } as const

const LABELS: Record<NamesEditorField, string> = {
  composer: DETAIL_LABELS.composer,
  learned_from: DETAIL_LABELS.learned_from,
  players: PLAYERS_LABEL,
}

/** What a names editor reports to its in-place editor: the edited list under its stored key. */
type NamesPatch = Partial<Record<(typeof LIST_KEYS)[NamesEditorField], string[]>>

const COMPOSER_SUGGESTIONS = [TRADITIONAL]

/**
 * A names field as names, inside the in-place editor a names row opens, so the tune page, the
 * tune form, batch edit, and the recording page all edit names the same way. The draft holds a name typed
 * but not added too, so closing the editor saves it.
 */
export function NamesEditorBody({
  field,
  initial,
  roomFor,
  onRenamed,
}: {
  field: NamesEditorField
  /** The names the editor opens with. */
  initial: readonly string[]
  /**
   * How many more names the list can take once it holds `names`, for a list that runs out of
   * room before the API's limit. Left out, the API's limit applies.
   */
  roomFor?: (names: readonly string[]) => number
  /** Runs after a rename, so a screen can carry a rename everywhere into names it holds. */
  onRenamed?: (rename: NameRenamed) => void
}) {
  const analytics = useAnalytics()
  const edit = useAttributeEdit<NamesPatch>()
  const [names, setNames] = useState(initial)
  const room = useMemo(() => roomFor?.(names), [roomFor, names])
  return (
    <NameListField
      label={LABELS[field]}
      names={names}
      room={room}
      alwaysSuggest={field === 'composer' ? COMPOSER_SUGGESTIONS : undefined}
      onChange={setNames}
      onDraft={(draft) => edit.onDraft({ [LIST_KEYS[field]]: draft })}
      onRenamed={(rename) => {
        onRenamed?.(rename)
        analytics.send('name_renamed', { scope: rename.scope, field })
      }}
    />
  )
}

/**
 * Composer or Learned From as a Details row of a form that saves as a whole, such as the tune
 * form or batch edit: its names as capsules, opening `NamesEditorBody` in place. What the editor
 * holds as it closes goes to `onChange`, and the form saves it with everything else.
 */
export function NamesEditorRow({
  field,
  names,
  emptyText = NOT_SET,
  roomFor,
  onOpen,
  onChange,
  onRenamed,
}: {
  field: NamesAttribute
  names: readonly string[]
  /** What the row reads with no names. */
  emptyText?: string
  /** Runs as the editor opens, such as to keep the names it opened with. */
  onOpen?: () => void
  roomFor?: (names: readonly string[]) => number
  onChange: (names: string[]) => void
  /** Runs after a rename, so the form can carry a rename everywhere into its other names. */
  onRenamed?: (rename: NameRenamed) => void
}) {
  const [isOpen, setOpen] = useState(false)
  // The names the editor opened with. A close is measured against them, not the live names, so
  // an edit that a sync has made match the live names is still saved.
  const [openedWith, setOpenedWith] = useState(names)
  const key = NAMES_VALUE[field]
  const stored: NamesPatch = { [key]: openedWith }
  return (
    <AttributeRowEditor
      label={DETAIL_LABELS[field]}
      text={null}
      emptyText={emptyText}
      variant="grouped"
      names={names}
      isOpen={isOpen}
      onOpen={() => {
        onOpen?.()
        setOpenedWith(names)
        setOpen(true)
      }}
      editor={{
        onOpenChange: setOpen,
        stored,
        onCommit: (patch: NamesPatch) => {
          const next = patch[key]
          if (next) onChange(next)
        },
      }}
    >
      <NamesEditorBody field={field} initial={names} roomFor={roomFor} onRenamed={onRenamed} />
    </AttributeRowEditor>
  )
}
