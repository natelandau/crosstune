import { act, renderHook } from '@testing-library/react'
import { beforeEach, describe, expect, it } from 'vitest'
import { recordingAnalytics } from '../../usage/testing'
import type { CrosstuneDb } from '../../db/schema'
import { SEARCHABLE_PROVIDERS } from '../../db/types'
import { openTestDb } from '../../test/db'
import { dataProviders } from '../../test/providers'
import { useMusicServicesSetting } from './useMusicServicesSetting'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

const setup = (analytics = recordingAnalytics()) => ({
  analytics,
  ...renderHook(() => useMusicServicesSetting(), { wrapper: dataProviders({ db, analytics }) }),
})

describe('useMusicServicesSetting', () => {
  it('writes a toggled service', async () => {
    const { result } = setup()
    await expect.poll(() => result.current.providers).toBeDefined()
    expect(result.current.providers?.has(SEARCHABLE_PROVIDERS[0]!)).toBe(true)
    act(() => result.current.toggle(SEARCHABLE_PROVIDERS[0]!, false))
    await expect.poll(() => result.current.providers?.has(SEARCHABLE_PROVIDERS[0]!)).toBe(false)
  })

  it('reports the full list of services after a toggle', async () => {
    const { result, analytics } = setup()
    await expect.poll(() => result.current.providers).toBeDefined()
    act(() => result.current.toggle(SEARCHABLE_PROVIDERS[0]!, false))
    await expect.poll(() => analytics.sends()).toHaveLength(1)
    expect(analytics.sends()).toEqual([
      {
        name: 'setting_changed',
        props: { setting: 'search_providers', value: SEARCHABLE_PROVIDERS.slice(1) },
      },
    ])
  })
})
