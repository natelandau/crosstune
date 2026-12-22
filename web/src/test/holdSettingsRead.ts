import Dexie from 'dexie'
import { onTestFinished, vi } from 'vitest'
import type { CrosstuneDb } from '../db/schema'

/**
 * Hold every read of the settings row, to check what a screen shows before the instruments are
 * read. Call the returned function to let the reads finish. The end of the test also does.
 */
export function holdSettingsRead(db: CrosstuneDb): () => void {
  let release = () => {}
  const gate = new Dexie.Promise<void>((resolve) => (release = () => resolve()))
  const get = db.user_settings.get.bind(db.user_settings) as (key: string) => Promise<unknown>
  vi.spyOn(db.user_settings, 'get').mockImplementation(((key: string) =>
    gate.then(() => get(key))) as never)
  onTestFinished(release)
  return release
}
