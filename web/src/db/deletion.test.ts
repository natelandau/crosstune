import Dexie from 'dexie'
import { describe, expect, it, onTestFinished } from 'vitest'
import { markedForDeletion, markForDeletion, settleMarkedDeletion } from './deletion'
import { saveAccountDeletedAt } from './meta'
import { databaseName, openDatabase } from './schema'
import { createUserDb } from '../test/db'

describe('settleMarkedDeletion', () => {
  it.each([
    ['nobody is signed in', null, false],
    ['another user is signed in', 'user_other', false],
    ['the marked user is still signed in', 'marked', true],
  ])('when %s, keeps the database only for the marked user', async (_case, signedIn, kept) => {
    const userId = await createUserDb()
    markForDeletion(userId)
    await settleMarkedDeletion(signedIn === 'marked' ? userId : signedIn)
    expect(await Dexie.exists(databaseName(userId))).toBe(kept)
    expect(markedForDeletion()).toEqual([])
  })

  it('deletes every marked database, not only the latest', async () => {
    const first = await createUserDb()
    const second = await createUserDb()
    markForDeletion(first)
    markForDeletion(second)
    await settleMarkedDeletion(null)
    expect(await Dexie.exists(databaseName(first))).toBe(false)
    expect(await Dexie.exists(databaseName(second))).toBe(false)
    expect(markedForDeletion()).toEqual([])
  })

  it.each([
    ['keeps', 'keepWorkServerLacks', true],
    ['deletes, as the person confirmed,', 'personConfirmed', false],
  ] as const)('%s a marked database that holds an unsent edit', async (_case, consent, kept) => {
    const userId = await createUserDb()
    const db = openDatabase(userId)
    await db.outbox.add({
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: {},
    })
    db.close()
    markForDeletion(userId, consent)
    await settleMarkedDeletion(null)
    expect(await Dexie.exists(databaseName(userId))).toBe(kept)
    expect(markedForDeletion()).toEqual([])
  })

  it('keeps and unmarks a marked database waiting on the account-deleted screen', async () => {
    const userId = await createUserDb()
    const db = openDatabase(userId)
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    db.close()
    markForDeletion(userId)
    await settleMarkedDeletion(null)
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    expect(markedForDeletion()).toEqual([])
  })

  it('keeps and unmarks a marked database a newer build wrote', async () => {
    const userId = `user_${crypto.randomUUID()}`
    const newer = new Dexie(databaseName(userId))
    newer.version(27).stores({ tunes: 'id', meta: 'key' })
    await newer.table('tunes').put({ id: 't1' })
    newer.close()
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    markForDeletion(userId)
    await settleMarkedDeletion(null)
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    expect(markedForDeletion()).toEqual([])
  })

  it('deletes nothing without a mark', async () => {
    const userId = await createUserDb()
    await settleMarkedDeletion(null)
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
  })
})
