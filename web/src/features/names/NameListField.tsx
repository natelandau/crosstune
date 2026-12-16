import { useRef, useState, type ClipboardEvent, type KeyboardEvent } from 'react'
import { Input, Label, TextField as AriaTextField } from 'react-aria-components'
import { renameName } from '../../commands/names'
import { useDb } from '../../db/DbProvider'
import { NAME_BREAK, replaceName, sameName, tidyNames } from '../../text/names'
import { Capsule } from '../../ui/Capsule'
import { FIELD_LABEL, FIELD_ROW_BARE } from '../../ui/form/FieldRow'
import { Group } from '../../ui/form/Group'
import { NO_ZOOM } from '../../ui/form/TextField'
import { PressableList, PressableOption } from '../../ui/PressableRow'
import { allNames, matchNames, recentNames, type NameUse } from './nameIndex'
import {
  ALL_NAMES,
  MATCHES,
  NAME_HELP,
  NAME_LABEL,
  NAME_PLACEHOLDER,
  USED_BEFORE,
  addName,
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

/** The suggestions' title and rows for the text in the field and the names already in it. */
function suggestionsFor(
  index: readonly NameUse[],
  names: readonly string[],
  typed: string | undefined,
  showAll: boolean,
): { title: string; rows: Suggestion[] } {
  const asRows = (uses: readonly NameUse[]): Suggestion[] =>
    uses.map((use) => ({ kind: 'name', name: use.name }))
  if (typed !== undefined) {
    const known =
      index.some((use) => sameName(use.name, typed)) || names.some((name) => sameName(name, typed))
    return {
      title: MATCHES,
      rows: [
        ...(known ? [] : [{ kind: 'new', name: typed } as const]),
        ...asRows(matchNames(index, typed, names)),
      ],
    }
  }
  const every = allNames(index, names)
  if (showAll) return { title: ALL_NAMES, rows: asRows(every) }
  const recent = recentNames(index, names)
  return {
    title: USED_BEFORE,
    rows: [
      ...asRows(recent),
      ...(every.length > recent.length ? [{ kind: 'showAll', count: every.length } as const] : []),
    ],
  }
}

/**
 * The editor of a list of names, such as a recording's players: the names as capsules, a field
 * that adds a name on Return or a comma, and suggestions from every name the user has stored.
 * Pressing a capsule renames that name here or everywhere. Call it inside the in-place editor of
 * Players, Learned From, or Composer, which saves the list `onChange` reports when it closes.
 */
export function NameListField({
  label,
  names,
  onChange,
  onRenamed,
}: {
  /** The field's name, such as Players, which names the group of capsules. */
  label: string
  names: readonly string[]
  onChange: (names: string[]) => void
  /** Runs after a rename, so the screen can report which kind it was. */
  onRenamed?: (scope: NameRename['scope']) => void
}) {
  const db = useDb()
  const index = useNameIndex()
  const [text, setText] = useState('')
  // The last capsule, picked by a Backspace in the empty field, which a second one removes.
  const [lastPicked, setLastPicked] = useState(false)
  const [showAll, setShowAll] = useState(false)
  const [renaming, setRenaming] = useState<string | null>(null)
  const input = useRef<HTMLInputElement>(null)

  const add = (entries: readonly string[]) => {
    const next = tidyNames([...names, ...entries])
    if (next.length !== names.length) onChange(next)
    setText('')
    setLastPicked(false)
    setShowAll(false)
  }

  const remove = (name: string) => {
    onChange(names.filter((each) => each !== name))
    setLastPicked(false)
    // The capsule that held focus has gone, so the field takes it rather than the page.
    input.current?.focus()
  }

  const type = (value: string) => {
    setLastPicked(false)
    const pieces = value.split(NAME_BREAK)
    const rest = pieces.pop() ?? ''
    if (pieces.length > 0) add(pieces)
    setText(pieces.length > 0 ? rest.trimStart() : value)
  }

  const paste = (event: ClipboardEvent<HTMLInputElement>) => {
    const pasted = event.clipboardData.getData('text/plain')
    if (!NAME_BREAK.test(pasted)) return
    // Pasted text with a break is a list: every name in it is added, the last one too.
    event.preventDefault()
    const field = event.currentTarget
    const start = field.selectionStart ?? text.length
    const end = field.selectionEnd ?? text.length
    add([text.slice(0, start) + pasted + text.slice(end)])
  }

  const keyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.nativeEvent.isComposing) return
    if (event.key === 'Enter') {
      event.preventDefault()
      if (text.trim() !== '') add([text])
    } else if (event.key === 'Backspace' && text === '') {
      const last = names.at(-1)
      if (last === undefined) return
      event.preventDefault()
      if (lastPicked) remove(last)
      else setLastPicked(true)
    }
  }

  const choose = (row: Suggestion) => {
    if (row.kind === 'showAll') {
      setShowAll(true)
      return
    }
    add([row.name])
    input.current?.focus()
  }

  const suggestions = suggestionsFor(index, names, tidyNames([text])[0], showAll)

  const rename = async ({ to, scope }: NameRename) => {
    if (renaming === null) return
    if (scope === 'everywhere') await renameName(db, renaming, to)
    onChange(replaceName(names, renaming, to))
    setRenaming(null)
    onRenamed?.(scope)
  }

  return (
    <div className="flex flex-col">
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
        <AriaTextField value={text} onChange={type} autoFocus className={FIELD_ROW_BARE}>
          <Label className={`${FIELD_LABEL} ps-4`}>{NAME_LABEL}</Label>
          <Input
            ref={input}
            placeholder={NAME_PLACEHOLDER}
            autoComplete="off"
            onKeyDown={keyDown}
            onPaste={paste}
            onBlur={() => setLastPicked(false)}
            className={`t-body placeholder:text-secondary min-h-(--size-row) min-w-0 flex-1 bg-transparent pe-4 text-end ${NO_ZOOM}`}
          />
        </AriaTextField>
      </Group>
      {suggestions.rows.length > 0 && (
        <Group header={suggestions.title}>
          <div className="group-rows flex max-h-80 flex-col overflow-y-auto">
            <PressableList aria-label={suggestions.title}>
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
