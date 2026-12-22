import { Plus } from 'lucide-react'
import { useRef, useState } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { instrumentName, isTuningKey, tuningKeyInstrument } from '../../domain/instruments'
import { Capsule } from '../../ui/Capsule'
import { StatusGlyph } from '../../ui/StatusGlyph'
import { useFocusAfterOverlay } from '../../ui/useFocusAfterOverlay'
import { ClaimedTip } from '../tips/ClaimedTip'
import { useTip } from '../tips/useTip'
import { attributeRowName, PROPERTY_BUTTONS_LABEL } from './attributeCopy'
import { AttributeMenu } from './AttributeMenu'
import { attributeLabel, propertyButtons, type PropertyButton } from './attributeRows'
import type { AttributeWrite } from './useAttributeWrite'
import type { TuneView } from './useTune'

/**
 * The buttons under a tune's title that edit its status, type, time signature, genre, and tunings
 * in place: each opens a menu that saves on pick. A set button shows its value, and an empty
 * tuning is dashed. The tip that explains
 * them shows under them on the page on screen.
 * @param write The header's writer, so a refusal shows under the title with any other.
 * @param showsTip True only on the page on screen, never on one held or reading behind it.
 */
export function TunePropertyButtons({
  view,
  instruments,
  write,
  showsTip,
}: {
  view: TuneView
  instruments: Instrument[]
  write: AttributeWrite
  showsTip: boolean
}) {
  const tip = useTip('tune_details', { ready: showsTip })
  const played = new Set(instruments)
  const buttons = propertyButtons(view, instruments)
  const tuningCount = buttons.filter((button) => isTuningKey(button.id)).length
  const group = useRef<HTMLDivElement>(null)
  // Clearing the type, time signature, or genre takes its button away, often with focus on it,
  // which the browser then drops to the page. Focus moves to Status, which always shows first.
  const [focusStatus, setFocusStatus] = useState(false)
  const keepFocusAfterButtonGone = (button: HTMLElement) => {
    const focused = document.activeElement
    if (!focused || focused === document.body) return
    queueMicrotask(() => {
      if (!button.isConnected && !focused.isConnected) setFocusStatus(true)
    })
  }
  useFocusAfterOverlay(
    () => group.current?.querySelector<HTMLElement>('button'),
    focusStatus,
    () => setFocusStatus(false),
  )
  return (
    <div className="flex flex-col gap-3">
      <div
        ref={group}
        role="group"
        aria-label={PROPERTY_BUTTONS_LABEL}
        className="flex flex-wrap gap-2"
      >
        {buttons.map((button) => (
          <PropertyButtonMenu
            key={button.id}
            button={button}
            view={view}
            played={played}
            write={write}
            namesInstrument={tuningCount > 1}
            onGone={keepFocusAfterButtonGone}
          />
        ))}
      </div>
      {showsTip && <ClaimedTip name="tune_details" tip={tip} />}
    </div>
  )
}

/** A property button's field name, and for a tuning, its instrument's name alone too. */
function buttonLabel(
  id: PropertyButton['id'],
  played: ReadonlySet<Instrument>,
): { name: string; short: string } {
  const instrument = tuningKeyInstrument(id)
  const name = attributeLabel(id, played)
  return { name, short: instrument ? instrumentName(instrument, played) : name }
}

/**
 * @param namesInstrument True when more than one tuning button shows, so a set tuning names its
 *   instrument to tell them apart. Every other set button shows its value alone.
 * @param onGone Called with the button as it leaves the page, and as a render swaps its ref.
 */
function PropertyButtonMenu({
  button,
  view,
  played,
  write,
  namesInstrument,
  onGone,
}: {
  button: PropertyButton
  view: TuneView
  played: ReadonlySet<Instrument>
  write: AttributeWrite
  namesInstrument: boolean
  onGone: (button: HTMLElement) => void
}) {
  const trigger = useRef<HTMLElement | null>(null)
  const { name, short } = buttonLabel(button.id, played)
  const face =
    button.id === 'status' ? (
      <StatusGlyph status={view.userTune.status} labelled />
    ) : button.value === null ? (
      <>
        <Plus className="size-3.5 shrink-0" aria-hidden />
        {name}
      </>
    ) : namesInstrument && isTuningKey(button.id) ? (
      <>
        <span className="text-secondary">{short}</span>
        {button.value}
      </>
    ) : (
      button.value
    )
  return (
    <AttributeMenu
      id={button.id}
      view={view}
      played={played}
      write={write}
      triggerRef={trigger}
      trigger={
        <Capsule
          ref={(element: HTMLElement | null) => {
            if (element) {
              trigger.current = element
              return
            }
            const gone = trigger.current
            trigger.current = null
            if (gone) onGone(gone)
          }}
          label={attributeRowName(name, button.value)}
          outline={button.value === null ? 'dashed' : 'solid'}
        >
          {face}
        </Capsule>
      }
    />
  )
}
