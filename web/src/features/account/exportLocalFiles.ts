import type { CrosstuneDb } from '../../db/schema'
import { localTimeZone } from '../../text/localDate'
import { createExport, downloadBlob } from '../settings/export/runExport'

/**
 * Downloads an export of `db` built from this device alone, never the network, so it works for
 * an account the server no longer holds and offline. Each recording whose audio is not here is
 * still listed in recordings.csv.
 */
export async function exportLocalFiles(db: CrosstuneDb, userId: string): Promise<void> {
  const { fileName, blob } = await createExport(db, userId, {
    now: new Date(),
    timeZone: localTimeZone(),
    fetchMissing: null,
  })
  downloadBlob(blob, fileName)
}
