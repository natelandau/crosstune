import { useId } from 'react'
import type { Plan } from '../../billing/plan'
import type { PlayingRecordings } from '../../billing/playingRecordings'
import { usePlan } from '../../billing/usePlan'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { Group } from '../../ui/form/Group'
import { PressableRow } from '../../ui/PressableRow'
import { useNow } from '../../ui/useNow'
import { membership } from '../plan/membership'
import {
  freeHelp,
  limitCount,
  PLAN_FREE,
  PLAN_GROUP,
  PLAN_PREMIUM,
  planCount,
  SEE_PLAN,
} from '../plan/planCopy'
import { usePremiumSheet } from '../plan/PremiumSheetProvider'
import { StorageSummary } from '../recordings/StorageSummary'
import { SETTINGS_GROUPS } from './settingsPaths'
import { PendingGroup } from './PendingGroup'

/** The plan's name with its end, or a free plan's recording count, as the Plan row shows them. */
function planLine(
  plan: Plan,
  playing: PlayingRecordings,
  now: Date,
): { name: string; detail?: string } {
  if (plan.kind !== 'premium') {
    return { name: PLAN_FREE, detail: limitCount(playing, planCount) ?? undefined }
  }
  const member = membership(plan, now)
  return {
    name: PLAN_PREMIUM,
    detail: member?.value ? `${member.label} ${member.value}` : undefined,
  }
}

/**
 * The account's plan, as a row that opens the Plan sheet, and how much of its storage is spent.
 * Buying and managing happen in the sheet. Nothing shows until a plan is known.
 */
export function PlanGroup() {
  const plan = usePlan()
  const playing = usePlayingRecordings()
  const now = useNow()
  const premium = usePremiumSheet()
  const hintId = useId()
  if (plan.kind === 'unknown') return <PendingGroup />
  const { name, detail } = planLine(plan, playing, new Date(now))
  return (
    <>
      <Group
        id={SETTINGS_GROUPS.plan}
        header={PLAN_GROUP}
        help={plan.recordingLimit === null ? undefined : freeHelp(plan.recordingLimit)}
      >
        <PressableRow
          aria-describedby={hintId}
          onPress={() => premium.open('plan', 'plan_group')}
          chevron
          className="py-2"
        >
          <span className="min-w-0 flex-1">
            <span className="block">{name}</span>
            {detail && <span className="t-secondary text-secondary block">{detail}</span>}
          </span>
          <span id={hintId} hidden>
            {SEE_PLAN}
          </span>
        </PressableRow>
      </Group>
      <StorageSummary />
    </>
  )
}
