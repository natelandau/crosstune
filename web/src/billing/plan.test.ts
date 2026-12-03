import { describe, expect, it } from 'vitest'
import type { LocalEntitlement } from '../db/types'
import { entitlementRow } from '../test/rows'
import { livePaidSources, nextPlanChange, OFFLINE_LEEWAY_MS, planFrom } from './plan'

const NOW = new Date('2026-10-10T12:00:00.000Z')
const DAY = 86_400_000
const iso = (ms: number) => new Date(ms).toISOString()
const at = (offsetMs: number) => iso(NOW.getTime() + offsetMs)

describe('planFrom', () => {
  it.each([
    ['stripe', -1000, true],
    ['apple', -1000, true],
    ['comp', -1000, true],
    ['stripe', DAY, false],
    ['apple', DAY, false],
    ['comp', DAY, false],
  ] as const)(
    'says whether a free account had Premium: %s ending %i ms from now',
    (source, offset, hadPremium) => {
      const row = entitlementRow({ premium_source: source, premium_expires_at: at(offset) })
      expect(planFrom(row, NOW).hadPremium).toBe(hadPremium)
    },
  )

  it('never had Premium without a grant or a row', () => {
    expect(planFrom(entitlementRow({ premium_source: null }), NOW).hadPremium).toBe(false)
    expect(planFrom(null, NOW).hadPremium).toBe(false)
  })

  it('carries autoRenews for a premium row only', () => {
    const grant = { premium_source: 'apple', premium_expires_at: at(DAY), auto_renews: true }
    expect(planFrom(entitlementRow(grant), NOW).autoRenews).toBe(true)
    expect(planFrom(entitlementRow({ ...grant, auto_renews: false }), NOW).autoRenews).toBe(false)
    expect(
      planFrom(entitlementRow({ ...grant, premium_expires_at: at(-30 * DAY) }), NOW).autoRenews,
    ).toBe(false)
    expect(planFrom(entitlementRow({ auto_renews: true }), NOW).autoRenews).toBe(false)
    expect(planFrom(null, NOW).autoRenews).toBe(false)
  })

  it('is unknown with no row, and gates nothing', () => {
    const plan = planFrom(null, NOW)
    expect(plan.kind).toBe('unknown')
    expect(plan.quotaBytes).toBeNull()
    expect(planFrom(undefined, NOW).kind).toBe('unknown')
  })

  it('is free at the very instant a grant expires', () => {
    expect(
      planFrom(
        entitlementRow({ premium_source: 'stripe', premium_expires_at: iso(NOW.getTime()) }),
        NOW,
      ).kind,
    ).toBe('free')
  })

  it('keeps an auto-renewing grant premium for 7 days past its expiry, judged by the device clock', () => {
    const grant = (daysAgo: number) =>
      entitlementRow({
        premium_source: 'apple',
        auto_renews: true,
        premium_expires_at: at(-daysAgo * DAY),
      })
    expect(planFrom(grant(3), NOW).kind).toBe('premium')
    expect(planFrom(grant(8), NOW).kind).toBe('free')
    expect(planFrom(grant(7), NOW).kind).toBe('free')
    expect(OFFLINE_LEEWAY_MS).toBe(7 * DAY)
  })

  it('gives a grant that does not auto-renew no leeway', () => {
    const row = entitlementRow({ premium_source: 'stripe', premium_expires_at: at(-DAY) })
    expect(planFrom(row, NOW).kind).toBe('free')
  })

  it('is premium for a comp with no expiry', () => {
    const plan = planFrom(entitlementRow({ premium_source: 'comp' }), NOW)
    expect(plan).toMatchObject({ kind: 'premium', source: 'comp', premiumEndsAt: null })
  })

  it('is free with no premium source', () => {
    expect(planFrom(entitlementRow(), NOW).kind).toBe('free')
  })
})

describe('nextPlanChange', () => {
  it('is null with no row, a comp, or nothing ahead', () => {
    expect(nextPlanChange(null, NOW)).toBeNull()
    expect(nextPlanChange(entitlementRow({ premium_source: 'comp' }), NOW)).toBeNull()
    expect(nextPlanChange(entitlementRow(), NOW)).toBeNull()
  })

  it('is the expiry plus the leeway for an auto-renewing grant', () => {
    const row = entitlementRow({
      premium_source: 'apple',
      auto_renews: true,
      premium_expires_at: at(-3 * DAY),
    })
    expect(nextPlanChange(row, NOW)).toEqual(new Date(at(4 * DAY)))
  })

  it('is the expiry for a grant that does not renew', () => {
    const row = entitlementRow({ premium_source: 'stripe', premium_expires_at: at(2 * DAY) })
    expect(nextPlanChange(row, NOW)).toEqual(new Date(at(2 * DAY)))
  })
})

describe('paid stores', () => {
  const stripe = (expires: number, autoRenews: boolean) => ({
    source: 'stripe' as const,
    expires_at: at(expires),
    auto_renews: autoRenews,
  })

  it('lists a store under a comp until its grant ends, with the leeway when it renews', () => {
    const lapsing = entitlementRow({ premium_source: 'comp', paid_grants: [stripe(-DAY, false)] })
    const renewing = entitlementRow({ premium_source: 'comp', paid_grants: [stripe(-DAY, true)] })
    const lapsed = entitlementRow({ premium_source: 'comp', paid_grants: [stripe(-8 * DAY, true)] })
    expect(livePaidSources(lapsing, NOW)).toEqual([])
    expect(livePaidSources(renewing, NOW)).toEqual(['stripe'])
    expect(livePaidSources(lapsed, NOW)).toEqual([])
    expect(planFrom(renewing, NOW).paidSources).toEqual(['stripe'])
  })

  it('wakes the plan clock when a paid grant under a comp ends', () => {
    const row = entitlementRow({ premium_source: 'comp', paid_grants: [stripe(DAY, false)] })
    expect(nextPlanChange(row, NOW)).toEqual(new Date(at(DAY)))
  })

  it('reads a row with no paid grants from an older server as none', () => {
    const row: Record<string, unknown> = entitlementRow({ premium_source: 'apple' })
    delete row.paid_grants
    expect(livePaidSources(row as unknown as LocalEntitlement, NOW)).toEqual(['apple'])
  })
})
