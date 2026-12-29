import { render, screen, waitFor } from '@testing-library/react'
import Dexie from 'dexie'
import { StrictMode, useEffect, useState } from 'react'
import { describe, expect, it, onTestFinished } from 'vitest'
import { DbProvider, useDb } from './DbProvider'
import type { CrosstuneDb } from './schema'
import { databaseName, deleteDatabase } from './schema'
import { createNewerDatabase } from '../test/db'

function Probe() {
  const db = useDb()
  const [result, setResult] = useState('pending')
  useEffect(() => {
    db.tunes
      .count()
      .then((count) => setResult(`ok:${count}`))
      .catch((error: Error) => setResult(`error:${error.name}`))
  }, [db])
  return <output data-testid="probe">{result}</output>
}

function Capture({ dbRef }: { dbRef: { current: CrosstuneDb | null } }) {
  const db = useDb()
  useEffect(() => {
    dbRef.current = db
  }, [db, dbRef])
  return null
}

/**
 * A user whose database is deleted once the test finishes, after the setup file's unmount, so
 * no provider still holds it open. DbProvider opens by user, so `openTestDb()` cannot replace it.
 */
function testUser(): string {
  const userId = `u-${crypto.randomUUID()}`
  onTestFinished(() => deleteDatabase(userId))
  return userId
}

describe('DbProvider', () => {
  it('leaves a database that was closed for good closed after it unmounts', async () => {
    const userId = testUser()
    const dbRef: { current: CrosstuneDb | null } = { current: null }
    const { unmount } = render(
      <DbProvider userId={userId}>
        <Capture dbRef={dbRef} />
      </DbProvider>,
    )
    await waitFor(() => expect(dbRef.current).not.toBeNull())
    const db = dbRef.current!
    await db.tunes.count()
    db.close()
    unmount()
    await expect(db.tunes.count()).rejects.toMatchObject({ name: 'DatabaseClosedError' })
  })

  it('serves queries after a StrictMode remount closes and reopens the database', async () => {
    const userId = testUser()
    const { getByTestId } = render(
      <StrictMode>
        <DbProvider userId={userId}>
          <Probe />
        </DbProvider>
      </StrictMode>,
    )
    await waitFor(() => expect(getByTestId('probe')).toHaveTextContent('ok:0'))
  })
})

describe('DbProvider with a newer database', () => {
  it('shows its fallback instead of the app and keeps the rows', async () => {
    const userId = testUser()
    await createNewerDatabase(userId)

    render(
      <DbProvider userId={userId} whenNewer={<p>newer database</p>}>
        <Probe />
      </DbProvider>,
    )

    expect(await screen.findByText('newer database')).toBeTruthy()
    expect(screen.queryByTestId('probe')).toBeNull()
    const survivor = new Dexie(databaseName(userId))
    try {
      await survivor.open()
      expect(await survivor.table('tunes').count()).toBe(1)
    } finally {
      survivor.close()
    }
  })

  it('shows its fallback once another tab upgrades the open database', async () => {
    const userId = testUser()
    render(
      <DbProvider userId={userId} whenNewer={<p>newer database</p>}>
        <Probe />
      </DbProvider>,
    )
    expect(await screen.findByText('ok:0')).toBeTruthy()

    await createNewerDatabase(userId)

    expect(await screen.findByText('newer database')).toBeTruthy()
    expect(screen.queryByTestId('probe')).toBeNull()
  })
})
