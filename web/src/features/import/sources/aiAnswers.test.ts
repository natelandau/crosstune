import { describe, expect, it } from 'vitest'
import {
  createAIAnswers,
  type AIQuestion,
  type GivenAnswer,
  type NoStore,
  type StoredPermission,
  type YesStore,
} from './aiAnswers'

const NEVER_ASKED: StoredPermission = { isAllowed: false, isTurnedOff: false }
const TURNED_OFF: StoredPermission = { isAllowed: false, isTurnedOff: true }
const ALLOWED: StoredPermission = { isAllowed: true, isTurnedOff: false }
const FULL_DISK = 'The disk is full.'

const PHOTOS: AIQuestion = { kind: 'photos' }
const LIST: AIQuestion = { kind: 'text', text: 'Lost Girl, Sally Ann' }
const SAME_LIST: AIQuestion = { kind: 'text', text: ' Lost Girl,\nSally  Ann' }
const OTHER_LIST: AIQuestion = { kind: 'text', text: 'Forked Deer' }

/** Holds all that waits for it, from `hold` to `release`. */
function createHold() {
  let release = () => {}
  let held = Promise.resolve()
  return {
    wait: () => held,
    hold: () => {
      held = new Promise((resolve) => (release = resolve))
    },
    release: () => release(),
  }
}

/** The answers of one import, over a store whose reads and writes can be held, or a write fail. */
function openImport(before: StoredPermission) {
  let stored = before
  let isFailing = false
  const reads = createHold()
  const writes = createHold()
  const write = async (next: StoredPermission) => {
    await writes.wait()
    if (isFailing) {
      isFailing = false
      throw new Error(FULL_DISK)
    }
    stored = next
  }
  const store: YesStore & NoStore = {
    read: async () => {
      await reads.wait()
      return stored
    },
    storeYes: () => write(ALLOWED),
    storeNo: (_, wasTurnedOff) =>
      write({ isAllowed: false, isTurnedOff: wasTurnedOff || stored.isTurnedOff }),
    withdrawYes: () => writes.wait(),
  }
  const answers = createAIAnswers()
  const saves: Promise<unknown>[] = []
  const noted = (given: GivenAnswer) => {
    saves.push(given.saved.catch((error: unknown) => error))
    return given
  }
  return {
    answers,
    store,
    stored: () => stored,
    allow: (question: AIQuestion) => noted(answers.allow(question, store)),
    refuse: (question: AIQuestion) => noted(answers.refuse(question, store)),
    /** The switch in Settings. Its own write is never held. */
    setSwitch: (next: StoredPermission) =>
      answers.replaceAll(async () => {
        stored = next
      }),
    hold: writes.hold,
    release: writes.release,
    holdReads: reads.hold,
    releaseReads: reads.release,
    failNextWrite: () => {
      isFailing = true
    },
    /** Another device, or another tab, changes what is stored. */
    changeElsewhere: (next: StoredPermission) => {
      stored = next
    },
    allWritten: () => Promise.all(saves),
  }
}
type Import = ReturnType<typeof openImport>

/** Lets the work that waits for nothing held go on. */
const settle = () => new Promise((resolve) => setTimeout(resolve))

type Press = (current: Import) => ReturnType<Import['allow']>
const yes =
  (question: AIQuestion): Press =>
  ({ allow }) =>
    allow(question)
const no =
  (question: AIQuestion): Press =>
  ({ refuse }) =>
    refuse(question)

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
  ['two lists', NEVER_ASKED, [yes(LIST), yes(OTHER_LIST), no(OTHER_LIST)], NEVER_ASKED],
  ['a yes and a no for photos', NEVER_ASKED, [yes(PHOTOS), no(PHOTOS)], NEVER_ASKED],
  ['a no and a yes for photos', NEVER_ASKED, [no(PHOTOS), yes(PHOTOS)], ALLOWED],
  ['all three for photos', NEVER_ASKED, [yes(PHOTOS), no(PHOTOS), yes(PHOTOS)], ALLOWED],
]

describe.each([
  ['pressed together', false],
  ['pressed while the write before runs', true],
])('answers %s', (_, isApart) => {
  it.each(ORDERS)('the last one is stored: %s', async (_, before, presses, expected) => {
    const current = openImport(before)
    current.hold()
    const lasts: (() => boolean)[] = []
    for (const press of presses) {
      lasts.push(press(current).isLast)
      if (isApart) await settle()
    }
    current.release()
    await current.allWritten()
    expect(current.stored()).toEqual(expected)
    expect(lasts.map((isLast) => isLast())).toEqual(
      presses.map((_, index) => index === presses.length - 1),
    )
  })
})

const allowAndRefuseDuringWrite =
  (question: AIQuestion) =>
  async ({ hold, allow, refuse, release }: Import) => {
    hold()
    allow(question)
    await settle()
    refuse(question)
    release()
  }
const turnOffElsewhere = ({ changeElsewhere }: Import) => changeElsewhere(TURNED_OFF)

it.each<[string, StoredPermission, ((current: Import) => unknown)[], StoredPermission]>([
  [
    'a no to another list after a yes that was not saved',
    NEVER_ASKED,
    [({ failNextWrite }) => failNextWrite(), yes(LIST), no(OTHER_LIST)],
    NEVER_ASKED,
  ],
  [
    'a no to another list after AI was turned off elsewhere',
    NEVER_ASKED,
    [yes(LIST), turnOffElsewhere, no(OTHER_LIST)],
    TURNED_OFF,
  ],
  [
    'a yes and a no, twice, with AI turned off elsewhere between',
    ALLOWED,
    [allowAndRefuseDuringWrite(LIST), turnOffElsewhere, allowAndRefuseDuringWrite(OTHER_LIST)],
    TURNED_OFF,
  ],
  [
    'the same with a yes that was not used',
    NEVER_ASKED,
    [yes(LIST), turnOffElsewhere, allowAndRefuseDuringWrite(OTHER_LIST)],
    TURNED_OFF,
  ],
  [
    'a yes after AI was turned off elsewhere',
    NEVER_ASKED,
    [yes(LIST), turnOffElsewhere, yes(OTHER_LIST)],
    ALLOWED,
  ],
  [
    'three of each, with the third yes before the second no is saved',
    NEVER_ASKED,
    [
      yes(PHOTOS),
      ({ hold }) => hold(),
      no(PHOTOS),
      ({ holdReads }) => holdReads(),
      yes(PHOTOS),
      no(PHOTOS),
      ({ release }) => release(),
      yes(PHOTOS),
      ({ releaseReads }) => releaseReads(),
      no(PHOTOS),
    ],
    NEVER_ASKED,
  ],
  [
    'a no in the next import, before the yes is saved',
    NEVER_ASKED,
    [
      ({ hold }) => hold(),
      yes(LIST),
      ({ answers, store }) => answers.startImport(store),
      no(LIST),
      ({ release }) => release(),
    ],
    NEVER_ASKED,
  ],
  [
    'the same, with a second yes that waits for the first no',
    NEVER_ASKED,
    [
      yes(LIST),
      ({ hold }) => hold(),
      no(LIST),
      yes(LIST),
      ({ answers, store }) => answers.startImport(store),
      no(LIST),
      ({ release }) => release(),
    ],
    NEVER_ASKED,
  ],
  [
    'the switch in Settings turned off while a yes is saved',
    NEVER_ASKED,
    [
      ({ hold }) => hold(),
      yes(LIST),
      ({ setSwitch }) => void setSwitch(TURNED_OFF),
      ({ release }) => release(),
    ],
    TURNED_OFF,
  ],
  [
    'the switch in Settings turned on while a no is saved',
    NEVER_ASKED,
    [
      yes(LIST),
      ({ hold }) => hold(),
      no(LIST),
      ({ setSwitch }) => void setSwitch(ALLOWED),
      ({ release }) => release(),
    ],
    ALLOWED,
  ],
])('the last answer is stored: %s', async (_, before, steps, expected) => {
  const current = openImport(before)
  for (const step of steps) {
    await step(current)
    await settle()
  }
  await current.allWritten()
  expect(current.stored()).toEqual(expected)
})

it('keeps a list from AI until a yes to it, whatever its white space', () => {
  const { answers, allow, refuse } = openImport(NEVER_ASKED)
  const isKept = () => answers.isKeptFromAI('LostGirl,SallyAnn')
  refuse(LIST)
  expect(isKept()).toBe(true)
  allow(OTHER_LIST)
  expect(isKept()).toBe(true)
  allow(SAME_LIST)
  expect(isKept()).toBe(false)
})

it.each<[string, (current: Import) => Promise<void>, StoredPermission]>([
  ['the next import opens', ({ answers, store }) => answers.startImport(store), TURNED_OFF],
  ['a no to another list', ({ refuse }) => refuse(OTHER_LIST).saved, TURNED_OFF],
  ['a yes', ({ allow }) => allow(OTHER_LIST).saved, ALLOWED],
])('holds a yes as taken back until its no is saved, or %s', async (_, next, expected) => {
  const current = openImport(TURNED_OFF)
  const { answers, hold, release, allow, refuse, failNextWrite, stored } = current
  hold()
  const { saved: savedYes } = allow(LIST)
  await settle()
  const { saved: savedNo } = refuse(LIST)
  expect(answers.isTakenBack('text')).toBe(true)
  release()
  await savedYes
  failNextWrite()
  await expect(savedNo).rejects.toThrow(FULL_DISK)
  expect(answers.isTakenBack('text')).toBe(true)
  expect(stored()).toEqual(ALLOWED)

  const saved = next(current)
  expect(stored()).toEqual(ALLOWED)
  await saved
  expect(answers.isTakenBack('text')).toBe(false)
  expect(stored()).toEqual(expected)
})

it('takes back no yes that was used', async () => {
  const { answers, allow, refuse, stored } = openImport(NEVER_ASKED)
  await allow(LIST).saved
  answers.keepYes('text')
  await refuse(LIST).saved
  expect(stored()).toEqual(ALLOWED)
})
