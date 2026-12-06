import { useId } from 'react'
// eslint-disable-next-line no-restricted-imports -- Record control, in the record color
import { Button as AriaButton } from 'react-aria-components'
import { RECORD_LABEL, RECORD_TEXT } from '../layout/tabs'
import { useShellCovered } from '../ui/overlayClaim'
import { RECORD_UNAVAILABLE, useRecordLauncher } from './recordLauncher'
import { PRESS } from '../ui/press'
import { AttentionRing } from '../ui/AttentionRing'
import { FIRST_RUN_MOTION } from '../theme/motion'
import { useRecordPulseRequested } from './recordPulse'

/**
 * The shell's one Record control: a floating round button beside the phone's tabs, a capsule at the
 * sidebar's foot. It hides behind any sheet or dialog, and while recording cannot start
 * it stays in place, disabled, with the reason as its description. A selecting screen takes
 * the tab bar, round button and all, while the sidebar's capsule stays.
 */
export function RecordControl({ shape }: { shape: 'circle' | 'capsule' }) {
  const { start, available } = useRecordLauncher()
  const covered = useShellCovered()
  const reasonId = useId()
  const circle = shape === 'circle'
  const pulseRequested = useRecordPulseRequested()
  return (
    <div
      data-testid="record-control"
      data-record-control
      aria-hidden={covered || undefined}
      inert={covered}
      className={circle ? 'shrink-0' : undefined}
    >
      <AttentionRing active={pulseRequested} repeats={FIRST_RUN_MOTION.recordPulseRepeats}>
        <AriaButton
          aria-label={RECORD_LABEL}
          aria-describedby={available ? undefined : reasonId}
          isDisabled={!available}
          onPress={() => start({ source: 'any_screen' })}
          data-lift
          className={`group ${
            circle
              ? `bg-surface border-default not-disabled:hover:bg-field inline-flex size-[62px] items-center justify-center rounded-full border ${PRESS}`
              : `t-body bg-field text-primary not-disabled:hover:bg-field-hover flex min-h-(--size-regular) w-full items-center justify-center gap-2 rounded-(--radius-capsule) px-4 disabled:opacity-60 ${PRESS}`
          }`}
        >
          <span
            aria-hidden
            className={`bg-record rounded-full group-disabled:opacity-40 ${circle ? 'size-6' : 'size-3'}`}
          />
          {!circle && <span aria-hidden>{RECORD_TEXT}</span>}
        </AriaButton>
      </AttentionRing>
      {!available && (
        <span id={reasonId} hidden>
          {RECORD_UNAVAILABLE}
        </span>
      )}
    </div>
  )
}
