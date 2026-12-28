import type { PlayingRecordings } from '../../billing/playingRecordings'
import { addedDay, formatCount, recordedTime } from '../../text/format'
import type { PremiumReason, PurchasePeriod } from '../../usage/events'

export const PLAN_GROUP = 'Plan'
export const PLAN_FREE = 'Free'
export const PLAN_PREMIUM = 'Premium'
export const PREMIUM_RECORDINGS_TITLE = 'Keep Every Recording with Its Tune'
export const LAPSED_PREMIUM_TITLE = 'Your Premium has ended'
export const EXPORT_THIS_RECORDING = 'Export This Recording'
export const EXPORT_EVERYTHING = 'Export Everything'
export const SEE_PLAN = 'See Your Plan'
export const PREMIUM_PLAN_TITLE = 'Crosstune Premium'
export const SUBSCRIBE = 'Subscribe'
export const MANAGE_SUBSCRIPTION = 'Manage Subscription'
export const WITHDRAW_LABEL = 'Withdraw for a Full Refund'
export const WITHDRAW_CONFIRM_ACTION = 'Withdraw'
export const WITHDRAW_CONFIRM_TITLE = 'Withdraw and refund?'
export const WITHDRAW_CONFIRM_BODY = 'We refund your first payment in full and Premium ends now.'
export const WITHDRAW_DONE = 'Your payment was refunded and Premium has ended.'
export const WITHDRAW_REFUSED = "This subscription can't be withdrawn."
export const WITHDRAW_WINDOW_CLOSED = 'The 14 days to withdraw have passed.'
export const WITHDRAW_ALREADY = 'This account has already withdrawn once.'
export const WITHDRAW_FAILED = "Withdrawing didn't finish. Try again in a moment."
export const MANAGE_APP_STORE = 'Manage in App Store Settings'
export const APP_STORE_SUBSCRIPTIONS_URL = 'https://apps.apple.com/account/subscriptions'
export const PERIOD_ANNUAL = 'Annual'
export const PERIOD_MONTHLY = 'Monthly'
export const BILLING_PERIOD = 'Billing Period'
export const SUBSCRIBE_OFFLINE = 'Subscribing needs a connection.'
export const SUBSCRIBE_UNAVAILABLE_TITLE = 'Subscribing is unavailable'
export const SUBSCRIBE_UNAVAILABLE_MESSAGE = 'Try again later.'
export const SUBSCRIBED = "You're on Premium."
export const SUBSCRIBE_FAILED_TITLE = "Subscribing didn't finish"
export const SUBSCRIBE_FAILED_MESSAGE = 'Try again in a moment.'
export const TERMS_OF_USE = 'Terms of Use'
export const PRIVACY_POLICY = 'Privacy Policy'
export const TERMS_URL = 'https://crosstune.app/terms'
export const PRIVACY_URL = 'https://crosstune.app/privacy'
export const PREMIUM_PITCH =
  "Unlimited recordings, with 3\u00A0GB synced across all your devices. That's about 800 three-minute recordings."
export const COMPARE_FREE = 'Free'
export const COMPARE_PREMIUM = 'Premium'
export const FEATURE_CATALOG = 'Tunes, lists, links, lyrics'
export const FEATURE_SPEED_AND_PITCH = 'Speed and pitch control'
export const FEATURE_LOOPS = 'Repeating loops'
export const FEATURE_ISOLATION = 'Instrument isolation'
export const FEATURE_TUNER = 'Tuner'
export const FEATURE_SCANS = 'Scans'
export const STORAGE_PREMIUM = '3\u00A0GB'
export const STORAGE_FREE = '100\u00A0MB'
export const FEATURE_RECORDINGS = 'Recordings'
export const FEATURE_SYNCED_STORAGE = 'Synced storage'
export const RECORDINGS_UNLIMITED = 'Unlimited'
export const BUY_PREMIUM = 'Buy Premium'
export const ON_PREMIUM = "You're on Premium"
export const THANKS = 'Thanks for keeping Crosstune going.'
export const RENEWS = 'Renews'
export const ENDS = 'Ends'
export const COMP_GRANT = 'Premium from Crosstune'
export const INCLUDED = "What's included"
export const INCLUDED_RECORD = 'Unlimited recordings'
export const INCLUDED_RECORD_DETAIL = 'From any device, saved to your tunes'
export const INCLUDED_EVERY_DEVICE = 'Recordings on every device'
export const INCLUDED_EVERY_DEVICE_DETAIL = 'Stored on our servers, 3\u00A0GB'

/** The Plan group's help line on a free account, which names its recording limit. */
export function freeHelp(limit: number): string {
  return `Free includes your tunes, scans, and ${limit} recordings, with ${STORAGE_FREE} synced. Premium adds unlimited recordings.`
}

/** The Plan sheet's line for a free account that holds as many recordings as its plan allows. */
export function atLimitBody(limit: number): string {
  return `You have ${limit} of ${limit} free recordings. Delete one to make room, or get Premium to record more.`
}

/** The Plan sheet's line for an account that holds more recordings than its limit lets play. */
export function overLimitBody(limit: number, counted: number): string {
  return `Your ${limit} oldest recordings play. Get Premium to play all ${formatCount(counted)}.`
}

/** The Recordings screen's count of a free account's recordings. */
export function freeCount(counted: number, limit: number): string {
  return `${formatCount(counted)} of ${limit} free recordings`
}

/** The Settings count of a free account's recordings. */
export function planCount(counted: number, limit: number): string {
  return `${formatCount(counted)} of ${limit} recordings`
}

/** The count of an account that holds more recordings than its limit lets play. */
export function overLimitCount(limit: number, counted: number): string {
  return `${limit} of ${formatCount(counted)} recordings play`
}

/**
 * A free account's count, worded by `withinLimit` until it holds more recordings than play.
 * Null for a plan with no limit.
 */
export function limitCount(
  { counted, limit }: Pick<PlayingRecordings, 'counted' | 'limit'>,
  withinLimit: (counted: number, limit: number) => string,
): string | null {
  if (limit === null) return null
  return counted > limit ? overLimitCount(limit, counted) : withinLimit(counted, limit)
}

/** The place a recording being made takes among a free account's recordings. */
export function recordingPlace(place: number, limit: number): string {
  return `Free recording ${place} of ${limit}`
}

/** About how many three-minute recordings Premium's storage holds. */
export const PREMIUM_RECORDING_ESTIMATE = 800

/** What a recording says when it takes the last place of the free plan. */
export function lastPlaceFilled(limit: number): string {
  return `You have ${limit} of ${limit} free recordings. Delete one to make room, or get Premium for ${STORAGE_PREMIUM}, about ${PREMIUM_RECORDING_ESTIMATE} recordings.`
}

/** The message for picked recording files a free plan had no room for. */
export function notAdded(count: number, limit: number): string {
  const files = count === 1 ? '1 file was' : `${formatCount(count)} files were`
  return `${files} not added. Your free plan holds ${limit} recordings.`
}

/** When the withdrawal window closes. The time is shown since the row hides at that instant. */
export function withdrawUntil(date: Date): string {
  const iso = date.toISOString()
  return `Available until ${addedDay(iso)}, ${recordedTime(iso)}`
}

/** The badge on the annual plan. */
export function save(percent: number): string {
  return `Save ${percent}%`
}

/**
 * How much the annual price saves against twelve monthly ones, as a whole percent, from the
 * store's micro amounts. Null when it saves less than one percent.
 */
export function saving(annualMicros: number, monthlyMicros: number): number | null {
  if (monthlyMicros <= 0) return null
  const yearOfMonths = monthlyMicros * 12
  const percent = Math.round((100 * (yearOfMonths - annualMicros)) / yearOfMonths)
  return percent >= 1 ? percent : null
}

/** An annual plan's price as RevenueCat formats it, per year. */
export function annualPrice(price: string): string {
  return `${price} a year`
}

export const WITHDRAWAL_TERMS = 'You can withdraw within 14 days for a full refund.'
/** The part every renewal disclosure shares, whatever its price, period, or withdrawal. */
export const RENEWS_UNTIL_CANCELLED = 'renewing automatically until you cancel.'

/**
 * The auto-renewal disclosure shown beside the buy button for the selected period. The
 * withdrawal is offered only while the account has not used it, since each account gets one.
 */
export function renewalTerms(price: string, period: PurchasePeriod, withdrawable: boolean): string {
  const unit = period === 'annual' ? 'year' : 'month'
  const terms = `${price} a ${unit}, ${RENEWS_UNTIL_CANCELLED} Cancel anytime with ${MANAGE_SUBSCRIPTION}, before the renewal date.`
  return withdrawable ? `${terms} ${WITHDRAWAL_TERMS}` : terms
}

/** A monthly plan's price as RevenueCat formats it, per month. */
export function monthlyPrice(price: string): string {
  return `${price} a month`
}

/** The recording a Plan sheet opened from, whose export it offers. */
export interface PremiumSubject {
  recordingId: string
}
/** The export a Plan context offers. */
export type PlanAction = 'export_recording' | 'export_all'
export interface PlanContext {
  title: string
  body: string
  action: PlanAction | null
}

/** What an account holds against its plan's limit. */
type RecordingCounts = Pick<PlayingRecordings, 'room' | 'counted' | 'limit'>

/** The recordings line. With room left, such as on a recording the server has not accepted, there
 * is no limit to explain. */
function recordingsBody({ room, counted, limit }: RecordingCounts): string {
  if (limit === null || room !== 0) return PREMIUM_PITCH
  return counted > limit ? overLimitBody(limit, counted) : atLimitBody(limit)
}

/** The export a recordings context offers: its subject's, else the account's, if it holds any. */
function recordingsAction(subject: PremiumSubject | null, counted: number): PlanAction | null {
  if (subject) return 'export_recording'
  return counted > 0 ? 'export_all' : null
}

/**
 * The Plan sheet's headline, the line under it, and the export it offers. A subject is honored
 * only for a recordings context.
 */
export function planContext(
  input: {
    reason: PremiumReason
    hadPremium: boolean
    subject: PremiumSubject | null
  } & RecordingCounts,
): PlanContext {
  const { reason, hadPremium, subject } = input
  switch (reason) {
    case 'recordings':
      return {
        title: hadPremium ? LAPSED_PREMIUM_TITLE : PREMIUM_RECORDINGS_TITLE,
        body: recordingsBody(input),
        action: recordingsAction(subject, input.counted),
      }
    case 'plan':
    case 'ai_reads':
      return { title: PREMIUM_PLAN_TITLE, body: PREMIUM_PITCH, action: null }
  }
}
