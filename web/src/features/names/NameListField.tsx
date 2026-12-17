import {
  useEffect,
  useId,
  useRef,
  useState,
  type ClipboardEvent,
  type FocusEvent,
  type KeyboardEvent,
} from 'react'
import { Input, Label, TextField as AriaTextField } from 'react-aria-components'
import { NAME_LIMITS, nameFits, renameName } from '../../commands/names'
import { useDb } from '../../db/DbProvider'
import { sameText } from '../../text/fold'
import { NAME_BREAK, replaceName, tidyNames } from '../../text/names'
import { Capsule } from '../../ui/Capsule'
import { FIELD_LABEL, FIELD_ROW_BARE } from '../../ui/form/FieldRow'
import { Group } from '../../ui/form/Group'
import { NO_ZOOM } from '../../ui/form/TextField'
import { PressableList, PressableOption } from '../../ui/PressableRow'
import { useLatest } from '../../ui/useLatest'
import { allNames, countNames, matchNames, recentNames, type NameUse } from './nameIndex'
import {
  ALL_NAMES,
  MATCHES,
  NAME_HELP,
  NAME_LABEL,
  LIST_FULL,
  NAME_PLACEHOLDER,
  NO_NAMES,
  USED_BEFORE,
  addName,
  nameRemoved,
  nameSelected,
  removeName,
  showAllNames,
} from './namesCopy'
import { RenameNameDialog, type NameRename } from './RenameNameDialog'
import { useNameIndex } from './useNameIndex'

/** One row under the field: a name to add, the typed text as a new name, or every name. */
type Suggestion =
  | { kind: 'name'; name: string }
  | { kind: 'new'; name: string }
  | { kind: 'showAll'; count: number }

const suggestionId = (row: Suggestion): string =>
  // A stored name never holds a line break, so these ids never meet a name's.
  row.kind === 'name' ? row.name : row.kind === 'new' ? '\nnew' : '\nall'

const suggestionLabel = (row: Suggestion): string =>
  row.kind === 'name' ? row.name : row.kind === 'new' ? addName(row.name) : showAllNames(row.count)

/**
 * The suggestions' title and rows for the text in the field and the names already in it. A name
 * in `always` that no stored name folds to is offered as if stored, and last in Used Before.
 */
function suggestionsFor(
  stored: readonly NameUse[],
  always: readonly string[],
  names: readonly string[],
  typed: string | undefined,
  showAll: boolean,
): { title: string; rows: Suggestion[] } {
  const unstored = always
    .filter((name) => !stored.some((use) => sameText(use.name, name)))
    .map((name) => ({ name, recordings: 0, tunes: 0, lastUsedAt: '' }))
  const index = [...stored, ...unstored]
  const asRows = (uses: readonly NameUse[]): Suggestion[] =>
    uses.map((use) => ({ kind: 'name', name: use.name }))
  if (typed !== undefined) {
    const known =
      index.some((use) => sameText(use.name, typed)) || names.some((name) => sameText(name, typed))
    return {
      title: MATCHES,
      rows: [
        ...(known ? [] : [{ kind: 'new', name: typed } as const]),
        ...asRows(matchNames(index, typed, names)),
      ],
    }
  }
  if (showAll) return { title: ALL_NAMES, rows: asRows(allNames(index, names)) }
  const recent = [...recentNames(stored, names), ...allNames(unstored, names)]
  const total = countNames(index, names)
  return {
    title: USED_BEFORE,
    rows: [
      ...asRows(recent),
      ...(total > recent.length ? [{ kind: 'showAll', count: total } as const] : []),
    ],
  }
}

const NO_EXTRA_NAMES: readonly string[] = []

/** A rename the user made: the name it replaced, the new name, and where it applies. */
export type NameRenamed = NameRename & { from: string }

/** What the field shows and reports, whichever way it reads the user's names. */
interface NameListProps {
  /** The field's name, such as Players, which names the group of capsules. */
  label: string
  names: readonly string[]
  onChange: (names: string[]) => void
  /**
   * Runs whenever the list that closing the editor now would keep changes: the names plus the
   * typed text not yet added, within the API's limits. Report it as the editor's draft, so a
   * close saves the typed text without adding it first.
   */
  onDraft?: (names: string[]) => void
  /**
   * Runs after a rename, so the screen can report which kind it was, and after a rename
   * everywhere, carry it into any other list of names the screen holds unsaved.
   */
  onRenamed?: (rename: NameRenamed) => void
  /** Focuses the Name field as it mounts, as an editor that opens to add a name does. */
  autoFocus?: boolean
  /**
   * How many more names the list can take. Defaults to the API's limit less the names shown;
   * an editor of many lists at once passes what its fullest list has left.
   */
  room?: number
  /** Names offered even when no row stores them, such as Traditional for a composer. */
  alwaysSuggest?: readonly string[]
}

/**
 * The editor of a list of names, such as a recording's players: the names as capsules, a field
 * that adds a name on Return or a comma, and suggestions from every name the user has stored.
 * Pressing a capsule renames that name here or everywhere. Call it inside the in-place editor of
 * Players, Learned From, or Composer, and report each `onDraft` to the editor's draft, which the
 * editor saves as it closes. Text typed and not yet added is in that draft, so a press on the
 * editor's Done changes nothing on the page mid-press. It is added as focus leaves the field for
 * anywhere outside the editor.
 */
export function NameListField(props: NameListProps) {
  const db = useDb()
  const index = useNameIndex()
  return (
    <NameListEditor
      {...props}
      index={index}
      renameEverywhere={(from, to) => renameName(db, from, to)}
    />
  )
}

/**
 * `NameListField` with its names and its rename handed in rather than read from the database,
 * for a demo of the control with sample names.
 */
export function NameListEditor({
  label,
  names,
  onChange,
  onDraft,
  onRenamed,
  autoFocus = true,
  room = NAME_LIMITS.count - names.length,
  alwaysSuggest = NO_EXTRA_NAMES,
  index,
  renameEverywhere,
}: NameListProps & {
  /** Every name the user has stored, which the suggestions and the rename note read. */
  index: readonly NameUse[]
  /** Changes `from` to `to` in every row that holds it. */
  renameEverywhere: (from: string, to: string) => Promise<unknown>
}) {
  const [text, setText] = useState('')
  // The last capsule, picked by a Backspace in the empty field, which a second one removes.
  const [lastPicked, setLastPicked] = useState(false)
  const [showAll, setShowAll] = useState(false)
  const [renaming, setRenaming] = useState<string | null>(null)
  // The name the last removal took out, which the status line states until the next edit.
  const [removed, setRemoved] = useState<string | null>(null)
  const root = useRef<HTMLDivElement>(null)
  const input = useRef<HTMLInputElement>(null)
  // Names the field the Name field and the suggestions belong to, since a screen can hold two.
  const fieldId = useId()
  const fullId = useId()

  /** The tidied names the list can take: within the API's limits and not already in it. */
  const addable = (tidy: readonly string[]): string[] =>
    tidy
      .filter((name) => nameFits(name) && !names.some((each) => sameText(each, name)))
      .slice(0, Math.max(0, room))

  const draft = [...names, ...addable(tidyNames([text]))]
  const draftRef = useLatest(draft)
  const onDraftRef = useLatest(onDraft)
  // Names never hold a line break, so the joined list changes exactly when the list does.
  const draftKey = draft.join('\n')
  useEffect(() => {
    onDraftRef.current?.(draftRef.current)
  }, [draftKey, draftRef, onDraftRef])

  /**
   * Add the names in `entries` that fit the API's limits, and return the field text that is left:
   * the names too long or past the most a list holds, so the user sees what was not added.
   */
  const add = (entries: readonly string[]): string => {
    const fresh = tidyNames(entries)
    const next = [...names, ...addable(fresh)]
    if (next.length !== names.length) onChange(next)
    setLastPicked(false)
    setShowAll(false)
    setRemoved(null)
    return fresh.filter((name) => !next.some((each) => sameText(each, name))).join(', ')
  }

  const remove = (name: string) => {
    onChange(names.filter((each) => each !== name))
    setLastPicked(false)
    setRemoved(name)
    // The capsule that held focus has gone, so the field takes it rather than the page.
    input.current?.focus()
  }

  const type = (value: string) => {
    setLastPicked(false)
    setRemoved(null)
    // Typing then clearing the field shows Used Before again, never the list Show All opened.
    setShowAll(false)
    const pieces = value.split(NAME_BREAK)
    const rest = pieces.pop() ?? ''
    if (pieces.length === 0) {
      setText(value)
      return
    }
    setText([add(pieces), rest.trimStart()].filter((part) => part !== '').join(', '))
  }

  const paste = (event: ClipboardEvent<HTMLInputElement>) => {
    const pasted = event.clipboardData.getData('text/plain')
    // A full list's field is read-only, and a paste would put refused names into it.
    if (room <= 0 || !NAME_BREAK.test(pasted)) return
    // Pasted text with a break is a list: every name in it is added, the last one too.
    event.preventDefault()
    const field = event.currentTarget
    const start = field.selectionStart ?? text.length
    const end = field.selectionEnd ?? text.length
    setText(add([text.slice(0, start) + pasted + text.slice(end)]))
  }

  const keyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.nativeEvent.isComposing) return
    if (event.key === 'Enter') {
      event.preventDefault()
      if (text.trim() !== '') setText(add([text]))
    } else if (event.key === 'Backspace' && text === '') {
      const last = names.at(-1)
      if (last === undefined) return
      event.preventDefault()
      if (lastPicked) remove(last)
      else {
        setLastPicked(true)
        setRemoved(null)
      }
    }
  }

  const choose = (row: Suggestion) => {
    if (row.kind === 'showAll') {
      setShowAll(true)
      return
    }
    setText(add([row.name]))
    input.current?.focus()
  }

  const leaveField = (event: FocusEvent<HTMLInputElement>) => {
    setLastPicked(false)
    // A press on a suggestion or a capsule acts on its own. A press elsewhere in the editor, such
    // as on Done, leaves the typed name in the draft, since adding it now would move Done away
    // from the pointer mid-press.
    const next = event.relatedTarget
    const surface = onDraft ? root.current?.closest('[role="dialog"]') : null
    if (next instanceof Node && (root.current?.contains(next) || surface?.contains(next))) return
    if (text.trim() !== '') setText(add([text]))
  }

  const lastName = names.at(-1)
  const status =
    lastPicked && lastName !== undefined
      ? nameSelected(lastName)
      : removed !== null
        ? nameRemoved(removed)
        : ''

  const full = room <= 0
  const suggestions = full
    ? { title: '', rows: [] }
    : suggestionsFor(index, alwaysSuggest, names, tidyNames([text])[0], showAll)

  const rename = async ({ to, scope }: NameRename) => {
    if (renaming === null) return
    if (scope === 'everywhere') await renameEverywhere(renaming, to)
    onChange(replaceName(names, renaming, to))
    setRenaming(null)
    onRenamed?.({ scope, from: renaming, to })
  }

  return (
    <div ref={root} className="flex flex-col">
      <p role="status" aria-live="polite" className="sr-only">
        {status}
      </p>
      <span id={fieldId} hidden>
        {label}
      </span>
      <span id={fullId} hidden>
        {LIST_FULL}
      </span>
      {names.length === 0 && <p className="t-secondary text-secondary px-4 pt-4">{NO_NAMES}</p>}
      {names.length > 0 && (
        <div role="group" aria-label={label} className="flex flex-wrap gap-2 px-4 pt-4">
          {names.map((name, position) => (
            <Capsule
              key={name}
              label={name}
              set
              aria-haspopup="dialog"
              isCurrent={lastPicked && position === names.length - 1}
              onPress={() => setRenaming(name)}
              onRemove={() => remove(name)}
              removeLabel={removeName(name)}
            />
          ))}
        </div>
      )}
      <Group footer={NAME_HELP}>
        <AriaTextField
          value={text}
          onChange={type}
          autoFocus={autoFocus}
          // Read-only rather than disabled, so the field keeps focus and its description is heard.
          isReadOnly={full}
          aria-describedby={full ? `${fieldId} ${fullId}` : fieldId}
          className={FIELD_ROW_BARE}
        >
          <Label className={`${FIELD_LABEL} ps-4`}>{NAME_LABEL}</Label>
          <Input
            ref={input}
            maxLength={NAME_LIMITS.name}
            placeholder={NAME_PLACEHOLDER}
            autoComplete="off"
            onKeyDown={keyDown}
            onPaste={paste}
            onBlur={leaveField}
            className={`t-body placeholder:text-secondary min-h-(--size-row) min-w-0 flex-1 bg-transparent pe-4 text-end ${NO_ZOOM}`}
          />
        </AriaTextField>
      </Group>
      {suggestions.rows.length > 0 && (
        <Group header={suggestions.title}>
          <div className="group-rows flex max-h-80 flex-col overflow-y-auto">
            <PressableList aria-label={`${label}, ${suggestions.title}`}>
              {suggestions.rows.map((row) => (
                <PressableOption
                  key={suggestionId(row)}
                  id={suggestionId(row)}
                  name={suggestionLabel(row)}
                  onPress={() => choose(row)}
                  className={row.kind === 'name' ? '' : 'text-accent font-medium'}
                >
                  <span className="min-w-0 flex-1 break-words">{suggestionLabel(row)}</span>
                </PressableOption>
              ))}
            </PressableList>
          </div>
        </Group>
      )}
      <RenameNameDialog
        name={renaming}
        names={names}
        index={index}
        onRename={rename}
        onClose={() => setRenaming(null)}
      />
    </div>
  )
}
