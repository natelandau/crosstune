import { Plus } from 'lucide-react'
import { useEffect, useRef, useState, type ReactNode } from 'react'
// eslint-disable-next-line no-restricted-imports -- Key tile drawn in the key colors
import { Button as AriaButton } from 'react-aria-components'
import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { useFrame } from '../../platform/frame'
import { AttributeEditor } from '../../ui/attributes/AttributeEditor'
import { ErrorLine } from '../../ui/ErrorLine'
import { KeyTileFace, PAGE_KEY_TILE_SHAPE } from '../../ui/KeyTileFace'
import { KEY, spokenKey } from '../../ui/keyName'
import { PRESS } from '../../ui/press'
import { RenamableTitle } from '../../ui/RenamableTitle'
import { ARCHIVED } from './archiveLabels'
import { Badge } from '../../ui/Badge'
import { takeKeyFocus } from './freshTune'
import { AttributeEditorBody } from './attributeEditors'
import { namedMode } from './keyMode'
import { TUNE_TITLE_LABEL } from './tuneFormCopy'
import { TunePropertyButtons } from './TunePropertyButtons'
import { TUNE_COLUMN } from './tuneColumn'
import { TUNE } from './tunePageCopy'
import { KEY_TILE_EMPTY } from './tuneScreenCopy'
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
  more,
  instruments,
  showsTip,
  isNew,
}: {
  tuneId: string
  /** The live tune, for the key editor; undefined while it reads and once it is gone. */
  view: TuneView | undefined
  attributes: TuneAttributes | null
  /** The title to show before the attributes have read; the attributes' own title wins. */
  title: string | undefined
  active: boolean
  actions: ReactNode
  /** The page's More, where it sits on the title's row rather than in the pane bar. */
  more?: ReactNode
  /** The instruments the musician plays; undefined while they read. */
  instruments: ReadonlySet<Instrument> | undefined
  /** True on the page that opens as the tune is added, whose buttons offer the empty tunings. */
  isNew: boolean
  /** True only on the page on screen, which may show the property buttons' tip. */
  showsTip: boolean
}) {
  const write = useAttributeWrite(tuneId)
  const mode = attributes?.modes[0]
  const morphs = useFrame() !== 'wide'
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
            <RenamableTitle
              title={attributes?.title ?? title}
              placeholder={TUNE}
              fieldLabel={TUNE_TITLE_LABEL}
              maxLength={TUNE_LIMITS.title}
              editable={attributes !== null}
              active={active}
              // Only off wide does a row title morph into this one; on wide the title lifts with
              // the page.
              transitionName={morphs ? tuneTitleTransition(tuneId) : undefined}
              onRename={(next) => write.write({ title: next })}
              trailing={more}
            />
            {attributes && attributes.alternateTitles.length > 0 && (
              <p className="t-secondary text-secondary">{attributes.alternateTitles.join(', ')}</p>
            )}
            {attributes?.archived && (
              <div className="self-start">
                <Badge>{ARCHIVED}</Badge>
              </div>
            )}
          </div>
        </div>
        {attributes && view && instruments && (
          <TunePropertyButtons
            view={view}
            instruments={instruments}
            isNew={isNew}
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
  const name = keyName ? `${KEY}, ${spokenKey(keyName)}${mode ? ` ${mode}` : ''}` : KEY_TILE_EMPTY
  return (
    <>
      <AriaButton
        ref={trigger}
        aria-label={name}
        aria-haspopup="dialog"
        onPress={() => setOpen(true)}
        data-key-tile
        className={`flex shrink-0 flex-col items-center justify-center ${PAGE_KEY_TILE_SHAPE} ${PRESS} ${
          keyName ? '' : 'text-secondary border-strong border-[1.5px] border-dashed'
        }`}
      >
        {keyName ? (
          <KeyTileFace keyName={keyName} mode={mode} size="page" />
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
