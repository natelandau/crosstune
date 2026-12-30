import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it } from 'vitest'
import { addedDay } from '../../text/format'
import {
  lastPlaceFilled,
  notAdded,
  atLimitBody,
  overLimitBody,
  LAPSED_PREMIUM_TITLE,
  MANAGE_SUBSCRIPTION,
  PREMIUM_PITCH,
  PREMIUM_PLAN_TITLE,
  PREMIUM_RECORDINGS_TITLE,
  planContext,
  renewalTerms,
  save,
  saving,
  WITHDRAW_LABEL,
  withdrawUntil,
} from './planCopy'

const at = (day: number, hour: number, minute = 0) => new Date(2026, 9, day, hour, minute)

describe('planContext', () => {
  const band = { recordingId: 'r1' }

  // Each row holds `counted` recordings on a plan with five places.
  it.each([
    ['recordings', true, 12, null, LAPSED_PREMIUM_TITLE, overLimitBody(5, 12), 'export_all'],
    ['recordings', true, 5, null, LAPSED_PREMIUM_TITLE, atLimitBody(5), 'export_all'],
    ['recordings', true, 12, band, LAPSED_PREMIUM_TITLE, overLimitBody(5, 12), 'export_recording'],
    ['recordings', false, 5, null, PREMIUM_RECORDINGS_TITLE, atLimitBody(5), 'export_all'],
    [
      'recordings',
      false,
      6,
      band,
      PREMIUM_RECORDINGS_TITLE,
      overLimitBody(5, 6),
      'export_recording',
    ],
    ['recordings', false, 2, band, PREMIUM_RECORDINGS_TITLE, PREMIUM_PITCH, 'export_recording'],
    ['recordings', false, 0, null, PREMIUM_RECORDINGS_TITLE, PREMIUM_PITCH, null],
    ['plan', false, 0, null, PREMIUM_PLAN_TITLE, PREMIUM_PITCH, null],
    ['plan', true, 12, null, PREMIUM_PLAN_TITLE, PREMIUM_PITCH, null],
    ['ai_reads', true, 12, null, PREMIUM_PLAN_TITLE, PREMIUM_PITCH, null],
  ] as const)(
    '%s, had Premium %s, %s recordings, subject %j',
    (reason, hadPremium, counted, subject, title, body, action) => {
      const room = Math.max(0, 5 - counted)
      expect(planContext({ reason, hadPremium, room, counted, limit: 5, subject })).toEqual({
        title,
        body,
        action,
      })
    },
  )
})

describe('saving', () => {
  it('saves 17 percent on the store prices', () => {
    expect(saving(49_990_000, 4_990_000)).toBe(17)
  })

  it('is null when the annual price saves less than a percent', () => {
    expect(saving(59_880_000, 4_990_000)).toBeNull()
    expect(saving(70_000_000, 4_990_000)).toBeNull()
  })

  it('rounds to the nearest whole percent', () => {
    // Against twelve months at 10: 114 saves 5%, 114.6 saves 4.5%, which rounds up, and 114.61
    // saves 4.49%.
    expect(saving(114_000_000, 10_000_000)).toBe(5)
    expect(saving(114_600_000, 10_000_000)).toBe(5)
    expect(saving(114_610_000, 10_000_000)).toBe(4)
    // Half a percent rounds up to the one percent the badge needs; under it shows nothing.
    expect(saving(119_400_000, 10_000_000)).toBe(1)
    expect(saving(119_410_000, 10_000_000)).toBeNull()
  })

  it('is null against a free or negative month', () => {
    expect(saving(49_990_000, 0)).toBeNull()
    expect(saving(49_990_000, -4_990_000)).toBeNull()
  })

  it('names the percentage', () => {
    expect(save(17)).toBe('Save 17%')
  })
})

describe('web billing labels', () => {
  it('match the ones the refund emails tell the customer to press', () => {
    const emails = readFileSync(
      resolve(import.meta.dirname, '../../../../api/src/crosstune/billing/emails.py'),
      'utf8',
    )
    expect(emails).toContain(WITHDRAW_LABEL)
    expect(emails).toContain(MANAGE_SUBSCRIPTION)
  })

  it('withdrawUntil names the last day', () => {
    const end = at(24, 9)
    expect(withdrawUntil(end)).toBe(`Available until ${addedDay(end.toISOString())}, 9:00 AM`)
  })
})

describe('renewalTerms', () => {
  it.each([
    ['annual', 'year'],
    ['monthly', 'month'],
  ] as const)('states the price, renewal, cancellation, and withdrawal for %s', (period, unit) => {
    expect(renewalTerms('$9.99', period, true)).toBe(
      `$9.99 a ${unit}, renewing automatically until you cancel. Cancel anytime with Manage Subscription, before the renewal date. You can withdraw within 14 days for a full refund.`,
    )
  })

  it('leaves out the withdrawal once the account has used it', () => {
    expect(renewalTerms('$9.99', 'monthly', false)).toBe(
      '$9.99 a month, renewing automatically until you cancel. Cancel anytime with Manage Subscription, before the renewal date.',
    )
  })
})

describe('the free plan recording limit copy', () => {
  it.each([
    [
      lastPlaceFilled(5),
      'You have 5 of 5 free recordings. Delete one to make room, or get Premium for 3\u00A0GB, about 800 recordings.',
    ],
    [notAdded(1, 5), '1 file was not added. Your free plan holds 5 recordings.'],
    [notAdded(3, 5), '3 files were not added. Your free plan holds 5 recordings.'],
  ])('words %s', (actual, expected) => {
    expect(actual).toContain(expected)
  })
})
