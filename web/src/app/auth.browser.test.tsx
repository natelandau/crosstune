import { act, renderHook, screen } from '@testing-library/react'
import type { CSSProperties } from 'react'
import Dexie from 'dexie'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useAuthSession } from '../auth/AuthContext'
import {
  SIGN_IN_PATH,
  SIGN_UP_PATH,
  SPLASH_LABEL,
  WELCOME_REASON,
  WHY_ACCOUNT_LINK,
} from '../auth/links'
import {
  ACCOUNT_DELETED,
  clearAccountDeletedNotice,
  clearLocalSignOut,
  hasAccountDeletedNotice,
  markAccountDeleted,
  markSignedOutLocally,
  rememberedUser,
  rememberUser,
} from '../auth/session'
import { markedForDeletion, markForDeletion } from '../db/deletion'
import { databaseName } from '../db/schema'
import { createUserDb } from '../test/db'
import { readSearchQuery, writeSearchQuery } from '../ui/searchSession'
import { CLERK_LOAD_GRACE_MS, useAuthGate, type GateClock } from '../auth/useAuthGate'
import { renderWithProviders } from '../test/render'
import { AuthGate } from './AuthGate'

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
  clearAccountDeletedNotice()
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

  it('forgets the user and their searches once signed out', () => {
    rememberUser('user_1')
    writeSearchQuery('catalog', 'soldier')
    writeSearchQuery('recordings', 'jig')
    renderHook(() => useAuthGate(fakeClock().clock))
    expect(rememberedUser()).toBeNull()
    expect(readSearchQuery('catalog')).toBe('')
    expect(readSearchQuery('recordings')).toBe('')
  })

  it('hands out one token getter that follows the Clerk state', async () => {
    clerk.userId = 'user_1'
    clerk.token = 'live'
    const { result, rerender } = renderHook(() => useAuthGate(fakeClock().clock))
    const getToken = result.current.getToken
    await expect(getToken()).resolves.toBe('live')
    clerk.userId = null
    rerender()
    expect(result.current.getToken).toBe(getToken)
    await expect(getToken()).resolves.toBeNull()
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

  it('keeps a locally signed-out user out and ends the session Clerk still holds', async () => {
    const signOut = vi.fn(async () => {})
    clerk.signOut = signOut
    clerk.userId = 'user_gone'
    markAccountDeleted()
    markSignedOutLocally('user_gone')
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
    )
    await expect.element(page.getByText(ACCOUNT_DELETED)).toBeVisible()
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

  it('keeps the account-deleted notice across remounts until someone signs in', async () => {
    markAccountDeleted()
    const gate = (
      <AuthGate>
        <p>signed in</p>
      </AuthGate>
    )
    const first = renderWithProviders(gate)
    await expect
      .element(page.getByRole('status').filter({ hasText: ACCOUNT_DELETED }))
      .toBeVisible()
    first.unmount()
    // A reload lands on the sign-in screen again, and the notice with it.
    const second = renderWithProviders(gate)
    await expect
      .element(page.getByRole('status').filter({ hasText: ACCOUNT_DELETED }))
      .toBeVisible()
    second.unmount()
    clerk.userId = 'user_next'
    renderWithProviders(gate)
    await expect.element(page.getByText('signed in')).toBeVisible()
    expect(hasAccountDeletedNotice()).toBe(false)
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

  async function renderAt(width: number, density: 'touch' | 'pointer' = 'pointer', height = 800) {
    await page.viewport(width, height)
    renderWithProviders(
      <AuthGate>
        <p>signed in</p>
      </AuthGate>,
      { density },
    )
    const form = page.getByText('Clerk sign-in form')
    await expect.element(form).toBeVisible()
    return { mark: accountMark(), form: form.element() }
  }

  const centerX = (box: DOMRect) => box.left + box.width / 2

  it.each([
    ['a phone', 375],
    ['a wide screen', 1200],
  ] as const)('keeps the mark above the form on %s', async (_, width) => {
    const { mark, form } = await renderAt(width)
    expect(mark.compareDocumentPosition(form) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    await expect
      .poll(() => mark.getBoundingClientRect().bottom <= form.getBoundingClientRect().top)
      .toBe(true)
  })

  it.each([
    ['a phone', 375],
    ['a wide screen', 1280],
  ] as const)('centers the form and the reason in the column on %s', async (_, width) => {
    const { mark, form } = await renderAt(width)
    const reason = page.getByText(WELCOME_REASON)
    await expect.element(reason).toBeVisible()
    const columnCenter = () => centerX(mark.getBoundingClientRect())
    await expect
      .poll(() => Math.abs(centerX(form.getBoundingClientRect()) - columnCenter()))
      .toBeLessThanOrEqual(2)
    await expect
      .poll(() => Math.abs(centerX(reason.element().getBoundingClientRect()) - columnCenter()))
      .toBeLessThanOrEqual(2)
    // Every line of a wrapped reason sits on the column's center, so the text is centered too.
    const lines = () => {
      const range = document.createRange()
      range.selectNodeContents(reason.element())
      return Array.from(range.getClientRects())
    }
    await expect
      .poll(() => Math.max(...lines().map((line) => Math.abs(centerX(line) - columnCenter()))))
      .toBeLessThanOrEqual(2)
  })

  it('sets the account-deleted notice between the mark and the form', async () => {
    markAccountDeleted()
    const { mark, form } = await renderAt(1200)
    const notice = page.getByRole('status').filter({ hasText: ACCOUNT_DELETED })
    await expect.element(notice).toBeVisible()
    await expect
      .poll(() => {
        const box = notice.element().getBoundingClientRect()
        return (
          box.top >= mark.getBoundingClientRect().bottom &&
          box.bottom <= form.getBoundingClientRect().top
        )
      })
      .toBe(true)
  })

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
