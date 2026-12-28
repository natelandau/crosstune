import { describe, expect, it } from 'vitest'
import type { AIReadKind } from '../../../db/types'
import {
  createAIAnswers,
  type AIQuestion,
  type PermissionStore,
  type StoredPermission,
} from './aiAnswers'

const NEVER_ASKED: StoredPermission = { isAllowed: false, isTurnedOff: false }
const TURNED_OFF: StoredPermission = { isAllowed: false, isTurnedOff: true }
const ALLOWED: StoredPermission = { isAllowed: true, isTurnedOff: false }

/** A store whose writes end only once it is released. */
function heldStore(before: StoredPermission) {
  let stored = before
  let release = () => {}
  const held = new Promise<void>((resolve) => (release = resolve))
  const write = async (next: StoredPermission) => {
    await held
    stored = next
  }
  const store: PermissionStore = {
    read: async () => stored,
    allow: () => write(ALLOWED),
    restore: (_, permission) => write(permission),
  }
  return { store, release, stored: () => stored }
}

const PHOTOS: AIQuestion = { kind: 'photos' }
const LIST: AIQuestion = { kind: 'text', text: 'Lost Girl, Sally Ann' }
const SAME_LIST: AIQuestion = { kind: 'text', text: ' Lost Girl,\nSally  Ann' }
const OTHER_LIST: AIQuestion = { kind: 'text', text: 'Forked Deer' }

/** Lets the work that waits for nothing held go on. */
const settle = () => new Promise((resolve) => setTimeout(resolve))

type Press = [AIQuestion, boolean]

const yes = (question: AIQuestion): Press => [question, true]
const no = (question: AIQuestion): Press => [question, false]
const ORDERS: [string, StoredPermission, Press[], StoredPermission][] = [
  ['a yes', NEVER_ASKED, [yes(LIST)], ALLOWED],
  ['a no', TURNED_OFF, [no(LIST)], TURNED_OFF],
  ['a yes and a no', NEVER_ASKED, [yes(LIST), no(LIST)], NEVER_ASKED],
  ['the same with AI turned off', TURNED_OFF, [yes(LIST), no(LIST)], TURNED_OFF],
  ['the same with a yes from before', ALLOWED, [yes(LIST), no(LIST)], ALLOWED],
  ['a no to it with other spaces', NEVER_ASKED, [yes(LIST), no(SAME_LIST)], NEVER_ASKED],
  ['a no to another list', NEVER_ASKED, [yes(LIST), no(OTHER_LIST)], ALLOWED],
  ['a no and a yes', NEVER_ASKED, [no(LIST), yes(LIST)], ALLOWED],
  ['a yes, a no, and a yes', NEVER_ASKED, [yes(LIST), no(LIST), yes(LIST)], ALLOWED],
  ['two of each', TURNED_OFF, [yes(LIST), no(LIST), yes(LIST), no(LIST)], TURNED_OFF],
  ['a yes and a no for photos', NEVER_ASKED, [yes(PHOTOS), no(PHOTOS)], NEVER_ASKED],
  ['a no and a yes for photos', NEVER_ASKED, [no(PHOTOS), yes(PHOTOS)], ALLOWED],
  ['all three for photos', NEVER_ASKED, [yes(PHOTOS), no(PHOTOS), yes(PHOTOS)], ALLOWED],
]

describe.each([
  ['pressed together', false],
  ['pressed while the write before runs', true],
])('answers %s', (_, isApart) => {
  it.each(ORDERS)('the last one is stored: %s', async (_, before, presses, expected) => {
    const answers = createAIAnswers()
    const { store, release, stored } = heldStore(before)
    const writes: Promise<void>[] = []
    const lasts: (() => boolean)[] = []
    for (const [question, isAllowed] of presses) {
      lasts.push(answers.give(question, isAllowed))
      writes.push(answers.store(question.kind, store))
      if (isApart) await settle()
    }
    release()
    await Promise.all(writes)
    expect(stored()).toEqual(expected)
    expect(lasts.map((isLast) => isLast())).toEqual(
      presses.map((_, index) => index === presses.length - 1),
    )
  })
})

it('keeps a list from AI until a yes to it, whatever its white space', () => {
  const answers = createAIAnswers()
  const isKept = () => answers.isKeptFromAI('LostGirl,SallyAnn')
  answers.give(LIST, false)
  expect(isKept()).toBe(true)
  answers.give(OTHER_LIST, true)
  expect(isKept()).toBe(true)
  answers.give(SAME_LIST, true)
  expect(isKept()).toBe(false)
})

it('says that a yes is taken back before the store does, and after its write failed', async () => {
  const answers = createAIAnswers()
  const kind: AIReadKind = 'photos'
  const { store, release } = heldStore(NEVER_ASKED)
  const failing: PermissionStore = {
    ...store,
    restore: async () => {
      throw new Error('The disk is full.')
    },
  }
  answers.give(PHOTOS, true)
  const storedYes = answers.store(kind, failing)
  await settle()
  answers.give(PHOTOS, false)
  const storedNo = answers.store(kind, failing)
  expect(answers.isTakenBack(kind)).toBe(true)
  release()
  await storedYes
  await expect(storedNo).rejects.toThrow('The disk is full.')
  expect(answers.isTakenBack(kind)).toBe(true)

  // A write that failed does not keep the next one from running.
  answers.give(PHOTOS, true)
  await answers.store(kind, failing)
  expect(answers.isTakenBack(kind)).toBe(false)
})

it('takes back no yes that was used', async () => {
  const answers = createAIAnswers()
  const { store, release, stored } = heldStore(NEVER_ASKED)
  release()
  answers.give(LIST, true)
  await answers.store('text', store)
  answers.keepYes('text')
  answers.give(LIST, false)
  await answers.store('text', store)
  expect(stored()).toEqual(ALLOWED)
})
