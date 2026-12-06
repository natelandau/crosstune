import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { createTipStore } from './tipStore'

const USER = 'user_1'
const KEY = `crosstune.tips.${USER}`

beforeEach(() => localStorage.clear())
afterEach(() => {
  localStorage.clear()
  vi.restoreAllMocks()
})

it('keeps a tip that waits for an event closed until it unlocks', () => {
  const store = createTipStore(USER)
  expect(store.isEligible('tune_actions')).toBe(false)
  store.unlock('tune_actions')
  expect(store.isEligible('tune_actions')).toBe(true)
})

it('opens a tip unlocked from the start until it is done', () => {
  const store = createTipStore(USER)
  expect(store.isEligible('link_options')).toBe(true)
  store.markDone('link_options')
  expect(store.isEligible('link_options')).toBe(false)
})

it('remembers unlocked and done tips across stores for the same user only', () => {
  const first = createTipStore(USER)
  first.unlock('tune_actions')
  first.unlock('archived_tunes')
  first.markDone('archived_tunes')

  const again = createTipStore(USER)
  expect(again.isEligible('tune_actions')).toBe(true)
  expect(again.isEligible('archived_tunes')).toBe(false)
  expect(createTipStore('user_2').isEligible('tune_actions')).toBe(false)
})

it('never opens a done tip again, even when its event comes again', () => {
  const store = createTipStore(USER)
  store.markDone('tune_actions')
  store.unlock('tune_actions')
  expect(createTipStore(USER).isEligible('tune_actions')).toBe(false)
})

it('tells subscribers of each change until they unsubscribe', () => {
  const store = createTipStore(USER)
  const listener = vi.fn()
  const unsubscribe = store.subscribe(listener)
  store.unlock('tune_actions')
  store.markDone('tune_actions')
  unsubscribe()
  store.unlock('list_order')
  expect(listener).toHaveBeenCalledTimes(2)
})

it.each([
  ['a value that is not JSON', '{'],
  ['a value of the wrong shape', '{"unlocked":"tune_actions"}'],
])('starts empty and warns without the user ID on %s', (_case, stored) => {
  localStorage.setItem(KEY, stored)
  const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
  const store = createTipStore(USER)
  expect(store.isEligible('tune_actions')).toBe(false)
  expect(warn).toHaveBeenCalledOnce()
  expect(JSON.stringify(warn.mock.calls)).not.toContain(USER)
})

it('keeps working in memory and warns without the user ID when storage is blocked', () => {
  const blocked = () => {
    throw new DOMException('blocked', 'SecurityError')
  }
  vi.spyOn(Storage.prototype, 'getItem').mockImplementation(blocked)
  vi.spyOn(Storage.prototype, 'setItem').mockImplementation(blocked)
  const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})

  const store = createTipStore(USER)
  store.unlock('tune_actions')
  expect(store.isEligible('tune_actions')).toBe(true)
  store.markDone('tune_actions')
  expect(store.isEligible('tune_actions')).toBe(false)
  expect(warn).toHaveBeenCalled()
  expect(warn.mock.calls.map(([message]) => String(message)).join()).not.toContain(USER)
})
