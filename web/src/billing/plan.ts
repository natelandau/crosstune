import { GRANT_SOURCES, type GrantSource } from '../api/vocabulary'
import type { LocalEntitlement } from '../db/types'

/** How long past its reported expiry an auto-renewing grant still counts, for a device that
 * has not synced the renewal. */
export const OFFLINE_LEEWAY_MS = 604_800_000
/** The free plan's limits for a row pulled from a server older than the fields, or no row. */
const DEFAULT_FREE_LIMITS = { recordings: 5, quotaBytes: 100_000_000 }

export type PlanKind = 'unknown' | 'premium' | 'free'
export type PaidSource = 'apple' | 'stripe'

export interface Plan {
  kind: PlanKind
  /** The grant that makes the plan premium; null when the plan is free or unknown. */
  source: GrantSource | null
  /** The expiry the row reports for its grant, before the leeway; null for no grant or one that never expires. It is kept after the grant lapses. */
  premiumEndsAt: Date | null
  /** The synced storage the plan gives; null while the plan is unknown. */
  quotaBytes: number | null
  /** How many recordings a free plan plays; null when all do, on a premium or unknown plan. */
  recordingLimit: number | null
  /** Whether the live premium grant renews on its own; false unless premium. */
  autoRenews: boolean
  /** Every store still billing the account, the reported grant's included; empty unless
   * premium. A comp that outlasts a subscription is reported over it. */
  paidSources: PaidSource[]
  /** Whether a free account's Premium ended, whatever its grant's source; false unless free. */
  hadPremium: boolean
}

const PAID_SOURCES: readonly PaidSource[] = ['apple', 'stripe']

function isGrantSource(value: string): value is GrantSource {
  return (GRANT_SOURCES as readonly string[]).includes(value)
}

/** The instant a grant stops counting, or null when it never expires. */
function endOf(expiresAt: string | null, autoRenews: boolean): number | null {
  if (expiresAt === null) return null
  return Date.parse(expiresAt) + (autoRenews ? OFFLINE_LEEWAY_MS : 0)
}

function grantEnd(row: LocalEntitlement): number | null {
  return endOf(row.premium_expires_at, row.auto_renews)
}

/** The row's paid grants, none for a row pulled from a server older than the field. */
function paidGrants(row: LocalEntitlement): LocalEntitlement['paid_grants'] {
  return row.paid_grants ?? []
}

/** The stores still billing the account at `now`, each judged as the reported grant is. */
export function livePaidSources(row: LocalEntitlement, now: Date): PaidSource[] {
  if (!isPremium(row, now)) return []
  const live = paidGrants(row)
    .filter((grant) => {
      const end = endOf(grant.expires_at, grant.auto_renews)
      return end === null || end > now.getTime()
    })
    .map((grant) => grant.source)
  return PAID_SOURCES.filter((paid) => paid === row.premium_source || live.includes(paid))
}

export function isPremium(row: LocalEntitlement, now: Date): boolean {
  if (row.premium_source === null) return false
  const end = grantEnd(row)
  return end === null || end > now.getTime()
}

/**
 * The plan a stored entitlements row gives at `now`. Expiry is judged by the device clock, so a
 * device that is offline or has not synced still turns free on time. No row means unknown, which
 * gates nothing: the server enforces, and a device that has not pulled must not flash disabled
 * rows.
 */
export function planFrom(row: LocalEntitlement | null | undefined, now: Date): Plan {
  return planOf(row, row ? isPremium(row, now) : false, row ? livePaidSources(row, now) : [])
}

/** The free plan's recording limit, whatever plan the row gives now. */
export function freeRecordingLimit(row: LocalEntitlement | null | undefined): number {
  return row?.free_recording_limit ?? DEFAULT_FREE_LIMITS.recordings
}

/** The plan for a row once its premium state and live paid stores are known, so a hook can
 * rebuild it only when the row or either changes. */
export function planOf(
  row: LocalEntitlement | null | undefined,
  premium: boolean,
  paidSources: PaidSource[],
): Plan {
  if (!row) {
    return {
      kind: 'unknown',
      source: null,
      premiumEndsAt: null,
      quotaBytes: null,
      recordingLimit: null,
      autoRenews: false,
      paidSources: [],
      hadPremium: false,
    }
  }
  const source = row.premium_source
  // The server keeps premium_source after a grant lapses, so a free row with a source lost it.
  return {
    kind: premium ? 'premium' : 'free',
    source: premium && source !== null && isGrantSource(source) ? source : null,
    premiumEndsAt:
      source === null || row.premium_expires_at === null ? null : new Date(row.premium_expires_at),
    quotaBytes: premium
      ? row.premium_quota_bytes
      : (row.free_quota_bytes ?? DEFAULT_FREE_LIMITS.quotaBytes),
    recordingLimit: premium ? null : freeRecordingLimit(row),
    autoRenews: premium && row.auto_renews,
    paidSources: premium ? paidSources : [],
    hadPremium: !premium && source !== null,
  }
}

/** Whether the plan splits recordings. Trim and practice go with each recording that plays. */
export function canSplit(plan: Plan): boolean {
  return plan.kind !== 'free'
}

/**
 * The next instant `planFrom` would answer differently for this row, or null when none is ahead,
 * so a hook can schedule one timer instead of polling.
 */
export function nextPlanChange(row: LocalEntitlement | null | undefined, now: Date): Date | null {
  if (!row) return null
  const candidates: number[] = []
  if (row.premium_source !== null) {
    const end = grantEnd(row)
    if (end !== null) candidates.push(end)
    for (const grant of paidGrants(row)) {
      const paidEnd = endOf(grant.expires_at, grant.auto_renews)
      if (paidEnd !== null) candidates.push(paidEnd)
    }
  }
  const ahead = candidates.filter((instant) => instant > now.getTime())
  return ahead.length === 0 ? null : new Date(Math.min(...ahead))
}
