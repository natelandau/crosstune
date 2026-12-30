import { act, renderHook, screen } from '@testing-library/react'
import { useState, type CSSProperties } from 'react'
import Dexie from 'dexie'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { useAuthSession } from '../auth/AuthContext'
import {
  SIGN_IN_PATH,
  SIGN_UP_PATH,
  SPLASH_LABEL,
  WELCOME_REASON,
  WHY_ACCOUNT_LINK,
} from '../auth/links'
import {
  accountDeletedHere,
  clearAccountDeletedHere,
  clearLocalSignOut,
  markAccountDeletedHere,
  markSignedOutLocally,
  rememberedUser,
  rememberUser,
} from '../auth/session'
import { markedForDeletion, markForDeletion } from '../db/deletion'
import { readSessionToken, saveAccountDeletedAt } from '../db/meta'
import { databaseName, openDatabase } from '../db/schema'
import { createUserDb } from '../test/db'
import { CLOSE, DELETE } from '../ui/confirmCopy'
import { readSearchQuery, writeSearchQuery } from '../ui/searchSession'
import { CLERK_LOAD_GRACE_MS, useAuthGate, type GateClock } from '../auth/useAuthGate'
import {
  heldDevicePoint,
  heldMapRegion,
  holdDevicePoint,
  holdMapRegion,
} from '../ui/mapRegionSession'
import { setOpenPlace, useOpenPlace } from '../ui/openPlaceSession'
import { renderWithProviders } from '../test/render'
import {
  ACCOUNT_DELETED_TITLE,
  DELETE_EVERYTHING_FROM_DEVICE,
  DELETED_ACCOUNT_NOTICE,
  KEPT_WORK_NOTICE,
  REVIEW,
} from '../features/account/keptDataCopy'
import { rememberedLocation, rememberLocation } from '../layout/destinations'
import { clearSessionState } from '../ui/clearSessionState'
import { AuthGate } from './AuthGate'
import type { AppRouter } from './router'
import { SignedInApp } from './SignedInApp'

const clerk = vi.hoisted(() => ({
  isLoaded: true,
  userId: null as string | null,
  signOut: async () => {},
  token: 'token',
  // The statuses of the sessions on Clerk's client, which can hold one it has not activated yet.
  sessionStatuses: [] as string[],
  // The props each Clerk form last received.
  signIn: {} as Record<string, unknown>,
  signUp: {} as Record<string, unknown>,
}))

vi.mock('@clerk/react', () => ({
  useAuth: () => ({
    isLoaded: clerk.isLoaded,
    isSignedIn: clerk.userId !== null,
    userId: clerk.userId,
    getToken: async () => clerk.token,
    signOut: clerk.signOut,
  }),
  useUser: () => ({ isLoaded: clerk.isLoaded, user: null }),
  useSessionList: () => ({
    isLoaded: clerk.isLoaded,
    sessions: clerk.sessionStatuses.map((status) => ({ status })),
  }),
  SignIn: (props: { appearance?: { elements?: Record<string, CSSProperties> } }) => {
    clerk.signIn = props
    // Mirrors Clerk's wrappers, which take their layout from the appearance's element styles.
    return (
      <div style={props.appearance?.elements?.rootBox}>
        <div style={{ height: 600, ...props.appearance?.elements?.cardBox }}>
          Clerk sign-in form
        </div>
      </div>
    )
  },
  SignUp: (props: Record<string, unknown>) => {
    clerk.signUp = props
    return <div>Clerk sign-up form</div>
  },
}))

interface FirstDraw {
  address: string
  /** Where the entry is in the browser's history, which the router needs to hold Back. */
  index: unknown
  search: string
  place: string | undefined
  catalog: string | undefined
}

const app = vi.hoisted(() => ({
  /** What each account's app could read when it was first drawn. */
  firstDraws: new Map<string, FirstDraw>(),
}))

vi.mock('./AppData', () => ({
  AppData: ({ router }: { router: AppRouter }) => {
    const { userId } = useAuthSession()
    const place = useOpenPlace()?.key
    if (!app.firstDraws.has(userId))
      app.firstDraws.set(userId, {
        address: router.state.location.pathname,
        index: (history.state as { idx?: unknown } | null)?.idx,
        search: readSearchQuery('catalog'),
        place,
        catalog: rememberedLocation('catalog'),
      })
    return null
  },
}))

const START_URL = location.href

/** A clock the test advances by hand, so the grace period never waits on real time. */
function fakeClock() {
  let pending: (() => void) | null = null
  let delay: number | null = null
  let starts = 0
  const clock: GateClock = {
    setTimer: (callback, ms) => {
      pending = callback
      delay = ms
      starts += 1
      return 1
    },
    clearTimer: () => {
      pending = null
    },
  }
  return {
    clock,
    fire: () => act(() => pending?.()),
    isPending: () => pending !== null,
    delay: () => delay,
    starts: () => starts,
  }
}

function Child() {
  const session = useAuthSession()
  return (
    <p>
      user:{session.userId} offline:{String(session.offline)}
    </p>
  )
}

/** Shows the account that it was first drawn for, like any state of the app under the gate. */
function OpenedAs() {
  const { userId } = useAuthSession()
  const [openedAs] = useState(userId)
  return <p>opened as {openedAs}</p>
}

function setOnline(online: boolean) {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(online)
}

beforeEach(() => {
  clerk.isLoaded = true
  clerk.userId = null
  clerk.signOut = async () => {}
  clerk.token = 'token'
  clerk.sessionStatuses = []
  clerk.signIn = {}
  clerk.signUp = {}
  setOnline(true)
})

afterEach(() => {
  // The mark lives in module memory as well as storage, so the setup's storage reset misses it.
  clearLocalSignOut()
  clearAccountDeletedHere()
  history.replaceState(null, '', START_URL)
  vi.restoreAllMocks()
})

describe('useAuthGate', () => {
  it('stays on the splash until the grace time ends, then admits a remembered user', () => {
    clerk.isLoaded = false
    rememberUser('user_1')
    const { clock, fire, isPending, delay } = fakeClock()
    const { result } = renderHook(() => useAuthGate(clock))
    expect(result.current.state).toBe('splash')
    expect(isPending()).toBe(true)
    expect(delay()).toBe(CLERK_LOAD_GRACE_MS)
    fire()
    expect(result.current).toMatchObject({ state: 'offline', userId: 'user_1' })
  })

  it.each([
    ['the splash before the grace time ends', false, 'splash'],
    ['sign-in once the grace time ends', true, 'signIn'],
  ])(
    'shows %s while Clerk holds an active session it has not made current',
    (_case, graceEnds, state) => {
      clerk.sessionStatuses = ['active']
      const { clock, fire, delay } = fakeClock()
      const { result } = renderHook(() => useAuthGate(clock))
      expect(delay()).toBe(CLERK_LOAD_GRACE_MS)
      if (graceEnds) fire()
      expect(result.current.state).toBe(state)
    },
  )

  it('admits a remembered user at once when the browser reports no connection', () => {
    clerk.isLoaded = false
    setOnline(false)
    rememberUser('user_1')
    const { result } = renderHook(() => useAuthGate(fakeClock().clock))
    expect(result.current.state).toBe('offline')
  })

  it.each([
    ['an unremembered user', () => {}],
    [
      'a remembered user marked for deletion',
      () => {
        rememberUser('user_1')
        markForDeletion('user_1')
      },
    ],
  ])('never admits %s without Clerk', (_case, arrange) => {
    clerk.isLoaded = false
    arrange()
    const { clock, fire } = fakeClock()
    const { result } = renderHook(() => useAuthGate(clock))
    fire()
    expect(result.current.state).toBe('splash')
  })

  it('deletes a database marked for deletion once Clerk shows that user signed out', async () => {
    await createUserDb('user_1')
    markForDeletion('user_1')
    renderHook(() => useAuthGate(fakeClock().clock))
    await expect.poll(() => Dexie.exists(databaseName('user_1'))).toBe(false)
    expect(markedForDeletion()).toEqual([])
  })

  it('signs in and remembers the user once Clerk has loaded', () => {
    clerk.userId = 'user_2'
    const { result } = renderHook(() => useAuthGate(fakeClock().clock))
    expect(result.current).toMatchObject({ state: 'signedIn', userId: 'user_2' })
    expect(rememberedUser()).toBe('user_2')
  })

  it('shows sign-in for a user signed out locally and ends Clerk session', async () => {
    const signOut = vi.fn(async () => {})
    clerk.signOut = signOut
    clerk.userId = 'user_gone'
    markSignedOutLocally('user_gone')
    const { result } = renderHook(() => useAuthGate(fakeClock().clock))
    expect(result.current).toMatchObject({ state: 'signIn', staleSession: true })
    await expect.poll(() => signOut.mock.calls.length).toBe(1)
  })

  it.each(['focus', 'online'])('tries the sign-out again on %s after it failed', async (event) => {
    const signOut = vi.fn(async () => {
      throw new Error('clerk refused')
    })
    clerk.signOut = signOut
    clerk.userId = 'user_gone'
    markSignedOutLocally('user_gone')
    renderHook(() => useAuthGate(fakeClock().clock))
    await expect.poll(() => signOut.mock.calls.length).toBe(1)
    // The listener calls signOut synchronously, so each poll adds at most one attempt, and one
    // lands once the failed attempt has settled.
    await expect
      .poll(() => {
        window.dispatchEvent(new Event(event))
        return signOut.mock.calls.length
      })
      .toBe(2)
  })

  it('starts no second sign-out while one is still running', async () => {
    let resolve = () => {}
    const signOut = vi.fn(
      () =>
        new Promise<void>((done) => {
          resolve = done
        }),
    )
    clerk.signOut = signOut
    clerk.userId = 'user_gone'
    markSignedOutLocally('user_gone')
    renderHook(() => useAuthGate(fakeClock().clock))
    await expect.poll(() => signOut.mock.calls.length).toBe(1)
    window.dispatchEvent(new Event('focus'))
    window.dispatchEvent(new Event('online'))
    // Each listener runs inside dispatchEvent, so the count is final here.
    expect(signOut).toHaveBeenCalledOnce()
    await act(async () => resolve())
  })

  it('forgets the user, their searches, their open place, and their map position once signed out', () => {
    const openPlace = renderHook(() => useOpenPlace())
    act(() => setOpenPlace({ key: 'name:the barn', recordingIds: ['r1'] }))
    rememberUser('user_1')
    writeSearchQuery('catalog', 'soldier')
    writeSearchQuery('recordings', 'jig')
    holdMapRegion({
      area: { latitude: 38, longitude: -81, latitudeDelta: 1, longitudeDelta: 1 },
      narrowing: '[]',
      openKey: null,
      followsOpenPin: false,
    })
    holdDevicePoint({ lat: 38, lon: -81 })
    renderHook(() => useAuthGate(fakeClock().clock))
    expect(rememberedUser()).toBeNull()
    expect(readSearchQuery('catalog')).toBe('')
    expect(readSearchQuery('recordings')).toBe('')
    expect(openPlace.result.current).toBeNull()
    expect(heldMapRegion()).toBeNull()
    expect(heldDevicePoint()).toBeNull()
  })

  it('hands out one token getter that follows the Clerk state', async () => {
    const userId = await createUserDb()
    clerk.userId = userId
    clerk.token = 'live'
    const { result, rerender } = renderHook(() => useAuthGate(fakeClock().clock))
    const getToken = result.current.getToken
    await expect(getToken()).resolves.toBe('live')
    // The token is saved in the background; the database delete must wait for that write.
    const db = openDatabase(userId)
    onTestFinished(() => db.close())
    await expect.poll(() => readSessionToken(db)).toBe('live')
    clerk.userId = null
    rerender()
    expect(result.current.getToken).toBe(getToken)
    await expect(getToken()).resolves.toBeNull()
  })

  it('keeps the database when the session ends through Clerk', async () => {
    const userId = await createUserDb()
    clerk.userId = userId
    const { rerender } = renderHook(() => useAuthGate(fakeClock().clock))
    clerk.userId = null
    rerender()
    expect(rememberedUser()).toBeNull()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
  })

  it('saves every token Clerk hands out in the signed-in user database', async () => {
    const userId = await createUserDb()
    clerk.userId = userId
    const { result } = renderHook(() => useAuthGate(fakeClock().clock))
    const db = openDatabase(userId)
    onTestFinished(() => db.close())
    for (const token of ['first', 'second']) {
      clerk.token = token
      await expect(result.current.getToken()).resolves.toBe(token)
      await expect.poll(() => readSessionToken(db)).toBe(token)
    }
  })
})

it('starts the grace timer once when the caller passes a new clock each render', () => {
  clerk.isLoaded = false
  const { clock, starts } = fakeClock()
  const { rerender } = renderHook(() => useAuthGate({ ...clock }))
  rerender()
  rerender()
  expect(starts()).toBe(1)
})

describe('AuthGate', () => {
  it('shows the named loading status while Clerk loads', async () => {
    clerk.isLoaded = false
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    const status = page.getByRole('status', { name: SPLASH_LABEL })
    await expect.element(status).toBeVisible()
    await expect.poll(() => status.element().getBoundingClientRect().width).toBeGreaterThan(0)
    expect(screen.queryByText(WELCOME_REASON)).toBeNull()
  })

  it('shows the mark, form, and reason when signed out', async () => {
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText(WELCOME_REASON)).toBeVisible()
    await expect.element(page.elementLocator(accountMark())).toBeVisible()
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
  })

  it.each([
    {
      status: 'active',
      shows: 'the splash',
      shown: () => page.getByRole('status', { name: SPLASH_LABEL }),
      hidden: () => page.getByRole('button', { name: WHY_ACCOUNT_LINK }),
    },
    {
      status: 'pending',
      shows: 'the account page',
      shown: () => page.getByRole('button', { name: WHY_ACCOUNT_LINK }),
      hidden: () => page.getByRole('status', { name: SPLASH_LABEL }),
    },
  ])(
    'shows $shows while Clerk holds a $status session it has not made current',
    async ({ status, shown, hidden }) => {
      history.replaceState(null, '', SIGN_UP_PATH)
      clerk.sessionStatuses = [status]
      renderWithProviders(
        <AuthGate>
          <p>signed in</p>
        </AuthGate>,
      )
      await expect.element(shown()).toBeVisible()
      await expect.element(hidden()).not.toBeInTheDocument()
    },
  )

  it('renders the children inside the session when signed in', async () => {
    clerk.userId = 'user_3'
    renderWithProviders(
      <AuthGate>
        <Child />
      </AuthGate>,
    )
    await expect.element(page.getByText('user:user_3 offline:false')).toBeVisible()
  })

  it('admits a remembered user offline once the browser reports no connection', async () => {
    clerk.isLoaded = false
    setOnline(false)
    rememberUser('user_4')
    renderWithProviders(
      <AuthGate>
        <Child />
      </AuthGate>,
    )
    await expect.element(page.getByText('user:user_4 offline:true')).toBeVisible()
  })

  it('starts the app anew when Clerk loads with another account than the remembered one', async () => {
    clerk.isLoaded = false
    setOnline(false)
    rememberUser('user_5')
    const openedAs = (userId: string) => page.getByText(`opened as ${userId}`)
    // A new element each time, as the same one is not drawn again.
    const gate = () => (
      <AuthGate>
        <OpenedAs />
      </AuthGate>
    )
    const { rerender } = renderWithProviders(gate())
    await expect.element(openedAs('user_5')).toBeVisible()
    clerk.isLoaded = true
    clerk.userId = 'user_6'
    rerender(gate())
    await expect.element(openedAs('user_6')).toBeVisible()
  })

  describe('what the app first shows once Clerk loads', () => {
    const TUNE = '/catalog/tune-of-the-remembered-one'
    const INDEX = 3
    const KEPT: FirstDraw = {
      address: TUNE,
      index: INDEX,
      search: 'soldier',
      place: 'name:the barn',
      catalog: TUNE,
    }
    const CLEARED: FirstDraw = {
      address: '/',
      index: INDEX,
      search: '',
      place: undefined,
      catalog: undefined,
    }
    // A new element each time, as the same one is not drawn again.
    const gate = () => (
      <AuthGate>
        <SignedInApp />
      </AuthGate>
    )

    beforeEach(() => {
      app.firstDraws.clear()
      history.replaceState({ idx: INDEX }, '', TUNE)
      writeSearchQuery('catalog', 'soldier')
      setOpenPlace({ key: 'name:the barn', recordingIds: ['r1'] })
      rememberLocation('catalog', TUNE)
      return clearSessionState
    })

    it.each([
      ['another account, after the app opened offline', { isSame: false, isOffline: true }],
      ['another account, before the app opened', { isSame: false, isOffline: false }],
      ['the same account', { isSame: true, isOffline: true }],
    ])('%s', async (_, { isSame, isOffline }) => {
      const rememberedId = `user_${crypto.randomUUID()}`
      const loadedId = isSame ? rememberedId : `user_${crypto.randomUUID()}`
      rememberUser(rememberedId)
      clerk.isLoaded = false
      setOnline(!isOffline)
      const { rerender } = renderWithProviders(gate())
      if (isOffline) await expect.poll(() => app.firstDraws.get(rememberedId)).toEqual(KEPT)
      clerk.isLoaded = true
      clerk.userId = loadedId
      rerender(gate())
      await expect.poll(() => app.firstDraws.get(loadedId)).toEqual(isSame ? KEPT : CLEARED)
      // The start page leads on to the catalog, which must happen before the next test.
      if (!isSame) await expect.poll(() => location.pathname).toBe('/catalog')
    })

    it('the page of a link that was opened before the sign-in', async () => {
      const userId = `user_${crypto.randomUUID()}`
      const { rerender } = renderWithProviders(gate())
      await expect.element(page.getByText(WELCOME_REASON)).toBeVisible()
      clerk.userId = userId
      rerender(gate())
      await expect.poll(() => app.firstDraws.get(userId)?.address).toBe(TUNE)
    })
  })

  it('keeps a locally signed-out user out and ends the session Clerk still holds', async () => {
    const signOut = vi.fn(async () => {})
    clerk.signOut = signOut
    clerk.userId = 'user_gone'
    markSignedOutLocally('user_gone')
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText(WELCOME_REASON)).toBeVisible()
    await expect.poll(() => signOut.mock.calls.length).toBe(1)
    expect(screen.queryByText('signed in')).toBeNull()
    expect(screen.queryByText('Clerk sign-in form')).toBeNull()
  })

  it('leaves the app once the local sign-out is marked', async () => {
    clerk.userId = 'user_gone'
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText('signed in')).toBeVisible()
    act(() => markSignedOutLocally('user_gone'))
    await expect.element(page.getByText('signed in')).not.toBeInTheDocument()
  })

  it('shows the account-deleted screen in place of sign-in across reloads until Delete', async () => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    const db = openDatabase(userId)
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    db.close()
    markAccountDeletedHere(userId)
    const gate = (
      <AuthGate>
        <p>signed in</p>
      </AuthGate>
    )
    const first = renderWithProviders(gate)
    await expect.element(page.getByRole('heading', { name: ACCOUNT_DELETED_TITLE })).toBeVisible()
    expect(screen.queryByText('Clerk sign-in form')).toBeNull()
    first.unmount()
    // A reload lands on the screen again.
    renderWithProviders(gate)
    await page.getByRole('button', { name: DELETE_EVERYTHING_FROM_DEVICE }).click()
    await page.getByRole('button', { name: DELETE, exact: true }).click()
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(accountDeletedHere()).toBeNull()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('closes the account-deleted screen to sign-in, keeping the database', async () => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    const db = openDatabase(userId)
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    db.close()
    markAccountDeletedHere(userId)
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await page.getByRole('button', { name: CLOSE }).click()
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    expect(accountDeletedHere()).toBe(userId)
  })

  it("hides a deleted account's screen after another user signs in and out", async () => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    const db = openDatabase(userId)
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    db.close()
    markAccountDeletedHere(userId)
    clerk.userId = 'user_other'
    const gate = (
      <AuthGate>
        <p>signed in</p>
      </AuthGate>
    )
    const signedIn = renderWithProviders(gate)
    await expect.element(page.getByText('signed in')).toBeVisible()
    signedIn.unmount()
    clerk.userId = null
    // A reload after the other user signs out.
    renderWithProviders(gate)
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(page.getByRole('heading', { name: ACCOUNT_DELETED_TITLE }).query()).toBeNull()
  })

  it("never shows another account's kept-data notice inside the app", async () => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    const db = openDatabase(userId)
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    db.close()
    clerk.userId = 'user_other'
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText('signed in')).toBeVisible()
    expect(page.getByText(DELETED_ACCOUNT_NOTICE).query()).toBeNull()
    expect(page.getByText(KEPT_WORK_NOTICE).query()).toBeNull()
    expect(page.getByRole('button', { name: REVIEW }).query()).toBeNull()
  })

  it('shows sign-in when the database the mark names is gone', async () => {
    markAccountDeletedHere(`user_${crypto.randomUUID()}`)
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
  })

  it.each([SIGN_UP_PATH, `${SIGN_UP_PATH}/`])(
    'shows the sign-up screen at %s when signed out',
    async (path) => {
      history.replaceState(null, '', path)
      renderWithProviders(
        <AuthGate>
          <p>signed in</p>
        </AuthGate>,
      )
      await expect.element(page.getByText('Clerk sign-up form')).toBeVisible()
      // Clerk's own subtitle carries the reason on sign-up.
      expect(screen.queryByText(WELCOME_REASON)).toBeNull()
      expect(screen.queryByText('Clerk sign-in form')).toBeNull()
    },
  )

  it('shows the sign-in screen anywhere else when signed out', async () => {
    history.replaceState(null, '', '/catalog')
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(screen.queryByText('Clerk sign-up form')).toBeNull()
  })

  it('links each Clerk form to the other screen', async () => {
    const gate = (
      <AuthGate>
        <p>signed in</p>
      </AuthGate>
    )
    const first = renderWithProviders(gate)
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(clerk.signIn).toMatchObject({ routing: 'hash', signUpUrl: SIGN_UP_PATH })
    first.unmount()
    history.replaceState(null, '', SIGN_UP_PATH)
    renderWithProviders(gate)
    await expect.element(page.getByText('Clerk sign-up form')).toBeVisible()
    expect(clerk.signUp).toMatchObject({ routing: 'hash', signInUrl: SIGN_IN_PATH })
  })
})

/** The mark is decorative, so it has no role or name: it is the column's direct svg child. */
function accountMark() {
  return document.querySelector('main > div > svg')!
}

describe('the sign-in layout', () => {
  afterEach(async () => {
    await page.viewport(390, 844)
  })

  async function renderAt(width: number, density: 'touch' | 'pointer') {
    await page.viewport(width, 800)
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
      { density },
    )
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
  }

  it.each([
    [320, 'touch'],
    [320, 'pointer'],
    [768, 'touch'],
    [768, 'pointer'],
    [1200, 'touch'],
    [1200, 'pointer'],
  ] as const)('never scrolls sideways at %ipx with %s density', async (width, density) => {
    await renderAt(width, density)
    await expect.poll(() => document.documentElement.scrollWidth <= window.innerWidth).toBe(true)
  })
})
