import { AnimatePresence } from 'motion/react'
import { useId, useState } from 'react'
import { Dialog, Heading } from 'react-aria-components'
import { NAME_LIMITS, nameFits } from '../../commands/names'
import { sameText } from '../../text/fold'
import { tidyNames } from '../../text/names'
import { Button } from '../../ui/Button'
import { CANCEL } from '../../ui/confirmCopy'
import { ErrorLine } from '../../ui/ErrorLine'
import { GROUP_CARD } from '../../ui/form/Group'
import { TextField } from '../../ui/form/TextField'
import { PointerOverlay } from '../../ui/PointerOverlay'
import { useAction } from '../../ui/useAction'
import type { NameUse } from './nameIndex'
import {
  CHANGE_EVERYWHERE,
  CHANGE_HERE_ONLY,
  EVERYWHERE_NOTE,
  NAME_LABEL,
  mergeNote,
  renameTitle,
  usedOn,
} from './namesCopy'

/** How a rename ends: the one new name, and whether it changes every row or this field only. */
export interface NameRename {
  to: string
  scope: 'here' | 'everywhere'
}

interface RenameProps {
  /** The name to rename, as the field holds it. */
  name: string
  /** The names in the field now, so a merge into one of them is named too. */
  names: readonly string[]
  index: readonly NameUse[]
  /** Does the rename; a rejection keeps the dialog open and shows why. */
  onRename: (rename: NameRename) => void | Promise<void>
  onClose: () => void
}

/** What the dialog says about where `name` is used and what Change Everywhere would do. */
function renameNote(
  name: string,
  to: string | null,
  names: readonly string[],
  index: readonly NameUse[],
): string | null {
  const use = index.find((each) => sameText(each.name, name))
  const usage = use && use.recordings + use.tunes > 0 ? usedOn(use.recordings, use.tunes) : null
  const other =
    to && !sameText(to, name)
      ? (index.find((each) => sameText(each.name, to))?.name ??
        names.find((each) => sameText(each, to)))
      : undefined
  const effect = other ? mergeNote(other) : usage ? EVERYWHERE_NOTE : null
  return [usage, effect].filter((part) => part !== null).join(' ') || null
}

function RenameSurface({ name, names, index, onRename, onClose }: RenameProps) {
  const [draft, setDraft] = useState(name)
  const action = useAction()
  const noteId = useId()
  const [first, ...more] = tidyNames([draft])
  // A rename takes exactly one name within the API's limit: a blank or a list changes nothing.
  const to = first !== undefined && more.length === 0 && nameFits(first) ? first : null
  const note = renameNote(name, to, names, index)
  const rename = (scope: NameRename['scope']) =>
    to === null ? undefined : action.attempt(() => Promise.resolve(onRename({ to, scope })))

  return (
    <PointerOverlay
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
      className="bg-page w-80 max-w-full rounded-(--radius) p-4 shadow-(--shadow-float)"
    >
      <Dialog aria-describedby={note ? noteId : undefined} className="flex flex-col outline-none">
        <Heading slot="title" level={2} className="t-heading pt-1">
          {renameTitle(name)}
        </Heading>
        <form
          className="flex flex-col"
          onSubmit={(event) => {
            // Return in the field is the default action.
            event.preventDefault()
            void rename('everywhere')
          }}
        >
          <div className={`${GROUP_CARD} mt-3`}>
            <TextField
              label={NAME_LABEL}
              value={draft}
              onChange={setDraft}
              maxLength={NAME_LIMITS.name}
              autoFocus
            />
          </div>
          {note && (
            <p id={noteId} aria-live="polite" className="t-body text-secondary pt-3">
              {note}
            </p>
          )}
          <ErrorLine error={action.error} place="field" />
          <div className="flex flex-col gap-2 pt-5">
            <Button
              variant="primary"
              fullWidth
              label={CHANGE_EVERYWHERE}
              isDisabled={to === null || action.pending}
              onPress={() => rename('everywhere')}
            />
            <Button
              variant="secondary"
              fullWidth
              label={CHANGE_HERE_ONLY}
              isDisabled={to === null || action.pending}
              onPress={() => rename('here')}
            />
            <Button variant="text" fullWidth label={CANCEL} onPress={onClose} />
          </div>
        </form>
      </Dialog>
    </PointerOverlay>
  )
}

/**
 * Asks how to rename a name in a name list: everywhere the user's rows hold it, or in this field
 * only. Shown while `name` is set, as a centered dialog over the editor on every frame.
 */
export function RenameNameDialog({
  name,
  ...rest
}: Omit<RenameProps, 'name'> & { name: string | null }) {
  return (
    <AnimatePresence>
      {name !== null && <RenameSurface key={name} name={name} {...rest} />}
    </AnimatePresence>
  )
}
