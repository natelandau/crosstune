import { expect } from 'vitest'
import type { EntitlementRow } from '../api/types'
import { describeSharedCases, expectSameInstant, loadSharedCases } from '../test/sharedCases'
import { nextPlanChange, planFrom, type Plan } from './plan'

type ExpectedPlan = {
  kind: string
  source: string | null
  premium_ends_at: string | null
  quota_bytes: number | null
  recording_limit: number | null
  auto_renews: boolean
  paid_sources: string[]
  had_premium: boolean
}

const cases = loadSharedCases<
  { row: EntitlementRow | null; now: string },
  { plan: ExpectedPlan; next_change: string | null }
>(import.meta.glob('../../../fixtures/plan/*.json', { eager: true, import: 'default' }), 'web')

const isoOf = (date: Date | null) => date?.toISOString() ?? null

function wirePlan(plan: Plan): ExpectedPlan {
  return {
    kind: plan.kind,
    source: plan.source,
    premium_ends_at: isoOf(plan.premiumEndsAt),
    quota_bytes: plan.quotaBytes,
    recording_limit: plan.recordingLimit,
    auto_renews: plan.autoRenews,
    paid_sources: plan.paidSources,
    had_premium: plan.hadPremium,
  }
}

describeSharedCases('premium judgment shared cases', cases, 15, ({ input, expected }) => {
  const now = new Date(input.now)
  const { premium_ends_at, ...plan } = wirePlan(planFrom(input.row, now))
  const { premium_ends_at: expectedPremiumEndsAt, ...expectedPlan } = expected.plan
  expect(plan).toEqual(expectedPlan)
  expectSameInstant(premium_ends_at, expectedPremiumEndsAt)
  expectSameInstant(isoOf(nextPlanChange(input.row, now)), expected.next_change)
})
