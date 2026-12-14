import { Plus, SquarePen } from 'lucide-react'
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
// eslint-disable-next-line no-restricted-imports -- Key tile drawn in the key colors
import { Button as AriaButton } from 'react-aria-components'
import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { usePaneTitleLine } from '../../layout/ColumnTitle'
import { useFrame } from '../../platform/frame'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { ErrorLine } from '../../ui/ErrorLine'
import { IconButton } from '../../ui/IconButton'
import { keyColor, pitchClass } from '../../ui/keyColor'
import { KEY, spokenKey } from '../../ui/keyName'
import { PRESS } from '../../ui/press'
import { useLatest } from '../../ui/useLatest'
import { ARCHIVED } from './archiveLabels'
import { takeKeyFocus } from './freshTune'
import { AttributeEditorBody } from './attributeEditors'
import { namedMode } from './attributeRows'
import { TUNE_TITLE_LABEL } from './tuneFormCopy'
import { TunePropertyButtons } from './TunePropertyButtons'
import { TUNE_COLUMN } from './tuneColumn'
import { TUNE } from './tunePageCopy'
import { EDIT_TITLE, KEY_TILE_EMPTY } from './tuneScreenCopy'
import { useAttributeWrite, type AttributeWrite } from './useAttributeWrite'
import type { TuneView } from './useTune'
import type { TuneAttributes } from './useTuneScreen'

/** The view-transition name a tune's title carries in its row and on its page. */
// eslint-disable-next-line react-refresh/only-export-components
export const tuneTitleTransition = (tuneId: string) => `tune-title-${tuneId}`

/**
 * The top of a tune's page, on the page background: the key tile in the key's color, the title in
 * the page title role, other names, the property buttons, and the action button row. The title
 * renames in place, and the tile opens the key editor. Off the phone More ends the title's row. Until the attributes have read it
 * is the title alone, or a hidden "Tune" while even that is unknown, so focus and the morph have
 * one heading to land on throughout.
 * `active` is false for a page held off screen, which leaves the pane bar's title to the page
 * on screen.
 */
export function TuneHeader({
  tuneId,
  view,
  attributes,
  title,
  active,
  actions,
  renameButton = true,
  more,
  instruments,
  showsTip,
}: {
  tuneId: string
  /** The live tune, for the key editor; undefined while it reads and once it is gone. */
  view: TuneView | undefined
  attributes: TuneAttributes | null
  /** The title to show before the attributes have read; the attributes' own title wins. */
  title: string | undefined
  active: boolean
  actions: ReactNode
  /** False leaves out the Rename button beside the title, where a tap on the title renames it. */
  renameButton?: boolean
  /** The page's More, where it sits on the title's row rather than in the pane bar. */
  more?: ReactNode
  /** The instruments the musician plays, one tuning button each; undefined while they read. */
  instruments: Instrument[] | undefined
  /** True only on the page on screen, which may show the property buttons' tip. */
  showsTip: boolean
}) {
  const write = useAttributeWrite(tuneId)
  const mode = attributes?.modes[0]
  return (
    <header className="pt-2 pb-5">
      <div className={`flex flex-col gap-4 ${TUNE_COLUMN}`}>
        <div className="flex items-center gap-4">
          {attributes && (
            <KeyTile
              tuneId={tuneId}
              write={write}
              view={view}
              keyName={attributes.key}
              mode={namedMode(mode) ? mode : undefined}
            />
          )}
          <div className="flex min-w-0 flex-1 flex-col gap-1">
            <Title
              tuneId={tuneId}
              title={attributes?.title ?? title}
              editable={attributes !== null}
              renameButton={renameButton}
              active={active}
              onRename={(next) => write.write({ title: next })}
              trailing={more}
            />
            {attributes && attributes.alternateTitles.length > 0 && (
              <p className="t-secondary text-secondary">{attributes.alternateTitles.join(', ')}</p>
            )}
            {attributes?.archived && (
              <p className="t-caption bg-field self-start rounded-(--radius-capsule) px-2 py-0.5">
                {ARCHIVED}
              </p>
            )}
          </div>
        </div>
        {attributes && view && instruments && (
          <TunePropertyButtons
            view={view}
            instruments={instruments}
            write={write}
            showsTip={showsTip}
          />
        )}
        <ErrorLine error={write.error} place="inline" />
        {attributes && actions}
      </div>
    </header>
  )
}

function KeyTile({
  tuneId,
  write,
  view,
  keyName,
  mode,
}: {
  tuneId: string
  /** The header's writer, so a refused key shows under the title with any other refusal. */
  write: AttributeWrite
  view: TuneView | undefined
  keyName: string | null
  mode: string | undefined
}) {
  const trigger = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState(false)
  useEffect(() => {
    if (takeKeyFocus(tuneId)) trigger.current?.focus()
  }, [tuneId])
  const pitch = keyName ? pitchClass(keyName) : null
  const colors: CSSProperties | undefined = keyName
    ? pitch === null
      ? { background: 'var(--field)', color: 'var(--text-primary)' }
      : { background: keyColor(pitch, 'background'), color: keyColor(pitch, 'text') }
    : undefined
  const name = keyName ? `${KEY}, ${spokenKey(keyName)}${mode ? ` ${mode}` : ''}` : KEY_TILE_EMPTY
  return (
    <>
      <AriaButton
        ref={trigger}
        aria-label={name}
        aria-haspopup="dialog"
        onPress={() => setOpen(true)}
        style={colors}
        data-key-tile
        className={`flex size-16 shrink-0 flex-col items-center justify-center rounded-2xl ${PRESS} ${
          keyName ? '' : 'text-secondary border-strong border-[1.5px] border-dashed'
        }`}
      >
        {keyName ? (
          <>
            <span className="text-[1.625rem] leading-none font-bold tracking-tight">{keyName}</span>
            {mode && <span className="t-caption font-medium">{mode}</span>}
          </>
        ) : (
          <span className="t-secondary flex items-center gap-0.5 font-medium">
            <Plus className="size-3.5 shrink-0" aria-hidden />
            {KEY}
          </span>
        )}
      </AriaButton>
      <AttributeEditor
        label={KEY}
        triggerRef={trigger}
        isOpen={open}
        onOpenChange={setOpen}
        stored={{}}
        gone={!view}
        onCommit={write.write}
      >
        {view && <AttributeEditorBody id="key" view={view} write={write} />}
      </AttributeEditor>
    </>
  )
}

/**
 * The page title, selectable. A click that selects nothing turns it into a field, as does the
 * Rename button beside it, when there is one, which shows on hover and focus, and always on
 * touch, which has no hover. Enter or leaving saves, Escape restores, and an emptied title
 * restores the stored one rather than saving.
 */
function Title({
  tuneId,
  title,
  editable,
  renameButton,
  active,
  onRename,
  trailing,
}: {
  tuneId: string
  title: string | undefined
  editable: boolean
  renameButton: boolean
  active: boolean
  onRename: (title: string) => void
  /** Set at the row's end, centered on the title's first line. */
  trailing?: ReactNode
}) {
  const heading = useRef<HTMLHeadingElement>(null)
  usePaneTitleLine(heading, active)
  // Only off wide does a row title morph into this one; on wide the title lifts with the page.
  const morphs = useFrame() !== 'wide'
  const [draft, setDraft] = useState<string | null>(null)
  const rename = useRef<HTMLButtonElement>(null)
  // Set as Enter or Escape ends the edit, so focus returns to the Rename button, or with none
  // to the title it renamed.
  const refocus = useRef(false)
  // Enter ends the edit and unmounts the field, which can also fire its blur.
  const settled = useRef(false)

  const editing = draft !== null
  useEffect(() => {
    if (editing || !refocus.current) return
    refocus.current = false
    const target = rename.current ?? heading.current
    target?.focus()
  }, [editing])

  const finish = (save: boolean, returnFocus: boolean) => {
    if (settled.current || draft === null) return
    settled.current = true
    const next = draft.trim()
    if (save && next && next !== title) onRename(next)
    setDraft(null)
    refocus.current = returnFocus
  }

  // A page that goes with the field still open, as Back by keyboard does with no blur, saves
  // the typed title as a blur would.
  const unsaved = useLatest({ draft, title, onRename })
  useEffect(
    () => () => {
      const { draft: typed, title: stored, onRename: save } = unsaved.current
      if (settled.current || typed === null) return
      const next = typed.trim()
      if (next && next !== stored) save(next)
    },
    [unsaved],
  )

  const start = () => {
    if (!title) return
    settled.current = false
    setDraft(title)
  }

  return (
    <div className="group flex items-start gap-1">
      {/* The heading keeps its place under the field, so the pane bar's watch on it holds. */}
      <div className="t-page-title grid min-w-0 flex-1">
        <h1
          ref={heading}
          // Takes focus back from the field where no Rename button shows, without a tab stop.
          tabIndex={renameButton ? undefined : -1}
          onClick={
            editable
              ? // A drag that selects the title's text is reading it, not renaming it.
                () => {
                  if (window.getSelection()?.isCollapsed ?? true) start()
                }
              : undefined
          }
          className={`[grid-area:1/1] ${title ? 't-page-title select-text' : 'sr-only'} ${editing ? 'invisible' : ''}`}
          style={morphs ? { viewTransitionName: tuneTitleTransition(tuneId) } : undefined}
        >
          {title ?? TUNE}
        </h1>
        {editing && (
          <input
            aria-label={TUNE_TITLE_LABEL}
            value={draft}
            maxLength={TUNE_LIMITS.title}
            enterKeyHint="done"
            autoFocus
            onFocus={(event) => event.currentTarget.select()}
            onChange={(event) => setDraft(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === 'Enter') {
                event.preventDefault()
                finish(true, true)
              } else if (event.key === 'Escape') {
                event.preventDefault()
                event.stopPropagation()
                finish(false, true)
              }
            }}
            onBlur={() => finish(true, false)}
            className="t-page-title bg-page-translucent -mx-1.5 min-w-0 rounded-(--radius) px-1.5 [grid-area:1/1]"
            // Over the field size the touch layout sets, so the field matches the title it covers.
            style={{ fontSize: 'inherit' }}
          />
        )}
      </div>
      {editable && renameButton && title && !editing && (
        <span
          data-rename
          className="shrink-0 opacity-0 group-hover:opacity-100 in-[html[data-density=touch]]:opacity-100 has-focus-visible:opacity-100"
        >
          <IconButton
            ref={rename}
            icon={SquarePen}
            label={`${EDIT_TITLE} ${title}`}
            onPress={start}
          />
        </span>
      )}
      {trailing && (
        <div className="t-page-title ms-auto flex h-[1lh] shrink-0 items-center">{trailing}</div>
      )}
    </div>
  )
}
