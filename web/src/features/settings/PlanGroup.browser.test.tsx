import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import type { Store } from '../../billing/store'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import { StoreProvider } from '../../billing/StoreProvider'
import { useEntitlement } from '../../billing/usePlan'
import { setStorage } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalEntitlement } from '../../db/types'
import { openTestDb } from '../../test/db'
import { fakeStore } from '../../test/fakeStore'
import { dataProviders } from '../../test/providers'
import { planSheet } from '../../test/planSheet'
import { renderWithProviders } from '../../test/render'
import { entitlementRow, oldestRecordings } from '../../test/rows'
import { FixedNow } from '../../ui/useNow'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { addedDay } from '../../text/format'
import {
  ENDS,
  freeHelp,
  overLimitCount,
  planCount,
  MANAGE_APP_STORE,
  MANAGE_SUBSCRIPTION,
  PLAN_FREE,
  PLAN_GROUP,
  PLAN_PREMIUM,
  RENEWS,
  SEE_PLAN,
  SUBSCRIBE,
} from '../plan/planCopy'
import { PremiumSheetProvider } from '../plan/PremiumSheetProvider'
import { STORAGE_USED } from '../recordings/recordingsCopy'
import { PlanGroup } from './PlanGroup'

const config = vi.hoisted(() => ({ portalUrl: '' }))

vi.mock('../../billing/storeConfig', () => ({
  storeConfig: () => ({ webKey: 'key', portalUrl: config.portalUrl }),
}))
vi.mock('@clerk/react', () => import('../../fixture/clerkStub'))

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  config.portalUrl = ''
})

const NOW = new Date(2026, 9, 10, 12)
const DAY = 86_400_000

/** Shows once the entitlements read has answered, so a test can tell "no row" from "not read yet". */
function SettledProbe() {
  return useEntitlement() === undefined ? null : <p data-testid="settled">settled</p>
}

async function mount(row?: Partial<LocalEntitlement>, store: Store | null = fakeStore()) {
  const analytics = recordingAnalytics()
  if (row) await db.entitlements.put(entitlementRow(row))
  await setStorage(db, { used_bytes: 12_000_000, quota_bytes: 999_000_000, max_file_bytes: 1 })
  const Providers = dataProviders({ db })
  renderWithProviders(
    <Providers>
      <AnalyticsProvider client={analytics}>
        <StoreProvider store={store}>
          <PlayingRecordingsProvider>
            <PremiumSheetProvider>
              <FixedNow value={NOW.getTime()}>
                <PlanGroup />
                <SettledProbe />
              </FixedNow>
            </PremiumSheetProvider>
          </PlayingRecordingsProvider>
        </StoreProvider>
      </AnalyticsProvider>
    </Providers>,
  )
  return { analytics }
}

const row = (name: string) => page.getByRole('button', { name })
const DATED = new RegExp(`^(${ENDS}|${RENEWS}) `)

describe('PlanGroup', () => {
  it('shows the free plan with its help and a storage meter', async () => {
    await mount({})
    await expect.element(page.getByText(PLAN_FREE, { exact: true })).toBeVisible()
    await expect.element(page.getByText(freeHelp(5))).toBeVisible()
    await expect
      .element(page.getByRole('progressbar', { name: STORAGE_USED }))
      .toHaveAttribute('aria-valuenow', '12')
  })

  it.each([
    { held: 2, count: planCount(2, 5) },
    { held: 7, count: overLimitCount(5, 7) },
  ])('counts $held recordings on the free plan', async ({ held, count }) => {
    await db.recordings.bulkPut(oldestRecordings(held))
    await mount({})
    await expect.element(page.getByText(count, { exact: true })).toBeVisible()
  })

  it('shows a comp with no end as Premium with no detail', async () => {
    await mount({ premium_source: 'comp' })
    await expect.element(page.getByText(PLAN_PREMIUM, { exact: true })).toBeVisible()
    expect(page.getByText(DATED).elements()).toHaveLength(0)
    expect(page.getByText(freeHelp(5)).elements()).toHaveLength(0)
  })

  it('shows when a comp with an end stops', async () => {
    const ends = new Date(NOW.getTime() + 30 * DAY)
    await mount({ premium_source: 'comp', premium_expires_at: ends.toISOString() })
    await expect
      .element(page.getByText(`${ENDS} ${addedDay(ends.toISOString())}`, { exact: true }))
      .toBeVisible()
  })

  it.each([
    ['an App Store subscription that renews', 'apple', true, RENEWS],
    ['an App Store subscription that ends', 'apple', false, ENDS],
    ['a web subscription that renews', 'stripe', true, RENEWS],
    ['a web subscription that ends', 'stripe', false, ENDS],
  ] as const)('shows when %s', async (_name, source, autoRenews, label) => {
    const ends = new Date(NOW.getTime() + 30 * DAY)
    await mount({
      premium_source: source,
      premium_expires_at: ends.toISOString(),
      auto_renews: autoRenews,
    })
    await expect
      .element(page.getByText(`${label} ${addedDay(ends.toISOString())}`, { exact: true }))
      .toBeVisible()
  })

  it('shows no date for a renewing subscription in its offline leeway', async () => {
    await mount({
      premium_source: 'stripe',
      premium_expires_at: new Date(NOW.getTime() - 2 * DAY).toISOString(),
      auto_renews: true,
    })
    await expect.element(page.getByText(PLAN_PREMIUM, { exact: true })).toBeVisible()
    expect(page.getByText(DATED).elements()).toHaveLength(0)
  })

  it('takes a premium quota from the row over the stored server quota', async () => {
    await mount({ premium_source: 'comp', premium_quota_bytes: 3_000_000_000 })
    await expect.element(page.getByText('12 MB of 3 GB used')).toBeVisible()
    await expect.element(page.getByRole('progressbar', { name: STORAGE_USED })).toBeVisible()
  })

  it('shows nothing without an entitlements row', async () => {
    await mount()
    await expect.element(page.getByTestId('settled')).toBeVisible()
    expect(page.getByText(PLAN_GROUP).elements()).toHaveLength(0)
    expect(page.getByText(PLAN_FREE, { exact: true }).elements()).toHaveLength(0)
  })

  it.each([
    ['a free account', {}],
    ['an App Store subscriber', { premium_source: 'apple' }],
    ['a web subscriber', { premium_source: 'stripe' }],
    ['a comp', { premium_source: 'comp' }],
  ] as [string, Partial<LocalEntitlement>][])(
    'the plan row opens the Plan sheet for %s',
    async (_name, entitlement) => {
      config.portalUrl = 'https://billing.example.com/portal'
      const { analytics } = await mount(entitlement)
      const planRow = page
        .getByRole('region', { name: PLAN_GROUP })
        .getByRole('button', { name: new RegExp(`^(${PLAN_FREE}|${PLAN_PREMIUM})`) })
      await expect.element(planRow).toHaveAccessibleDescription(SEE_PLAN)
      await planRow.click()
      await expect
        .poll(() => analytics.sends().filter((send) => send.name === 'premium_sheet_shown'))
        .toEqual([
          {
            name: 'premium_sheet_shown',
            props: { reason: 'plan', from: 'plan_group', presentation: 'sheet' },
          },
        ])
      await expect.element(planSheet()).toBeVisible()
    },
  )

  it('opens the plan row with no store configured', async () => {
    const { analytics } = await mount({}, null)
    await page.getByRole('button', { name: new RegExp(`^${PLAN_FREE} `) }).click()
    await expect
      .poll(() => analytics.sends().filter((send) => send.name === 'premium_sheet_shown'))
      .toEqual([
        {
          name: 'premium_sheet_shown',
          props: { reason: 'plan', from: 'plan_group', presentation: 'sheet' },
        },
      ])
    await expect.element(planSheet()).toBeVisible()
  })

  it('offers no buying or managing in the group', async () => {
    config.portalUrl = 'https://billing.example.com/portal'
    await mount({ premium_source: 'stripe' })
    await expect.element(row(PLAN_PREMIUM)).toBeVisible()
    expect(
      page.getByRole('region', { name: PLAN_GROUP }).getByRole('button').elements(),
    ).toHaveLength(1)
    expect(page.getByText(SUBSCRIBE, { exact: true }).elements()).toHaveLength(0)
    expect(page.getByText(MANAGE_SUBSCRIPTION, { exact: true }).elements()).toHaveLength(0)
    expect(page.getByText(MANAGE_APP_STORE, { exact: true }).elements()).toHaveLength(0)
  })
})
