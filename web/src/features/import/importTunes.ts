import type { Instrument } from '../../api/vocabulary'
import { addTunesToList } from '../../commands/bulk'
import { activeLinksForTune, addLink, type LinkInput } from '../../commands/links'
import { createList } from '../../commands/lists'
import {
  LIST_NOT_FOUND,
  NOTHING_TO_IMPORT,
  RowGoneError,
  TUNE_NOT_FOUND,
} from '../../commands/messages'
import { turnOnInstruments } from '../../commands/settings'
import {
  createTune,
  setArchived,
  updateTune,
  updateUserTune,
  type TuneInput,
  type UserTuneInput,
} from '../../commands/tunes'
import { writeTx } from '../../commands/write'
import type { CrosstuneDb } from '../../db/schema'
import type { CatalogEntry } from '../../db/types'
import { normalizeUrl } from '../links/normalizeUrl'
import type { FoundTune } from './foundTune'
import { mergeAdds, missingLinks } from './review/merge'
import { sameNameTest } from './review/sameName'

export type ImportListChoice =
  { kind: 'none' } | { kind: 'new'; name: string } | { kind: 'existing'; listId: string }

/**
 * One checked row of the review. `row` is its key, which an error that needs an answer gives
 * back.
 */
export type PlannedTune =
  | {
      row: string
      kind: 'new'
      /** The titles that the row's question is about, which can be fewer than the tune has. */
      ownTitles: readonly string[]
      tune: TuneInput
      userTune: UserTuneInput
      links: LinkInput[]
    }
  /** `links` is what the merge adds. The links in `found` are not read. */
  | { row: string; kind: 'merge'; userTuneId: string; found: FoundTune; links: LinkInput[] }

export interface ImportPlan {
  /** In the order that the merges apply and the list keeps. */
  tunes: PlannedTune[]
  list: ImportListChoice
  /** The instruments to add to the musician's own in Settings. */
  turnOn: Instrument[]
  /** The Clerk user ID that the settings row belongs to. */
  settingsUserId: string
  /** The user tunes of the catalog that the person's answers were made with. */
  reviewedUserTuneIds: ReadonlySet<string>
}

export interface ImportResult {
  /** The added and merged tunes in order, each once, also when several rows merged into it. */
  userTuneIds: string[]
  added: number
  /** The rows merged into a catalog tune. */
  merged: number
  listId: string | null
  listCreated: boolean
  /** The tunes put on the list, without those already on it. */
  listed: number
}

/** A merge names a tune that is no longer in the catalog, so its row needs a new answer. */
export class TuneGoneError extends RowGoneError {
  readonly rows: string[]
  readonly isListGone: boolean

  /**
   * @param rows - The key of every row whose tune is gone.
   * @param isListGone - Whether the chosen list is gone too, so it needs a new choice as well.
   */
  constructor(rows: string[], isListGone: boolean) {
    super(TUNE_NOT_FOUND)
    this.name = 'TuneGoneError'
    this.rows = rows
    this.isListGone = isListGone
  }
}

/** The list to add to no longer exists, so the person needs to choose again. */
export class ListGoneError extends RowGoneError {
  constructor() {
    super(LIST_NOT_FOUND)
    this.name = 'ListGoneError'
  }
}

/** A tune that the review did not know has the name of one to add, so its row needs an answer. */
export class UnansweredNameError extends Error {
  readonly rows: string[]

  /** @param rows - The key of every row that shares its name with such a tune. */
  constructor(rows: string[]) {
    super(`Expected an answer for ${rows.length} tunes with the name of a tune in the catalog`)
    this.name = 'UnansweredNameError'
    this.rows = rows
  }
}

/** Find the rows to add that share a name with a catalog tune that the review did not know. */
async function findUnansweredRows(
  db: CrosstuneDb,
  { tunes, reviewedUserTuneIds }: ImportPlan,
): Promise<string[]> {
  // The keys come from an index, so a large catalog is not read again.
  const ids = await db.user_tunes.toCollection().primaryKeys()
  const unknownIds = ids.filter((id) => !reviewedUserTuneIds.has(id))
  const unknown = await Promise.all(unknownIds.map((id) => liveEntry(db, id)))
  const hasSameName = sameNameTest(unknown.flatMap((entry) => (entry ? entry.tune : [])))
  return tunes.flatMap((planned) =>
    planned.kind === 'new' && hasSameName(planned.ownTitles) ? planned.row : [],
  )
}

async function liveEntry(db: CrosstuneDb, userTuneId: string): Promise<CatalogEntry | null> {
  const userTune = await db.user_tunes.get(userTuneId)
  if (!userTune || userTune.deleted_at) return null
  const tune = await db.tunes.get(userTune.tune_id)
  return tune && !tune.deleted_at ? { tune, userTune } : null
}

async function isChosenListGone(db: CrosstuneDb, choice: ImportListChoice): Promise<boolean> {
  if (choice.kind !== 'existing') return false
  const list = await db.lists.get(choice.listId)
  return !list || list.deleted_at !== null
}

/** Save each link that the tune does not have, at the address the API would store. */
async function addMissingLinks(
  db: CrosstuneDb,
  tuneId: string,
  current: readonly { url: string }[],
  links: readonly LinkInput[],
): Promise<void> {
  for (const link of missingLinks(current, links)) {
    const url = normalizeUrl(link.url.trim(), link.provider, link.provider_ref ?? null)
    await addLink(db, tuneId, { ...link, url })
  }
}

/** Writes only the rows the merge changes, so it never outdates an edit from another device. */
async function mergeIntoEntry(
  db: CrosstuneDb,
  entry: CatalogEntry,
  found: FoundTune,
  links: readonly LinkInput[],
): Promise<void> {
  const { tune, userTune } = entry
  const currentLinks = await activeLinksForTune(db, tune.id)
  const change = mergeAdds(entry, currentLinks, found)
  if (Object.keys(change.tune).length > 0) await updateTune(db, tune.id, change.tune)
  if (Object.keys(change.userTune).length > 0) {
    await updateUserTune(db, userTune.id, change.userTune)
  }
  if (change.restoresFromArchive) await setArchived(db, userTune.id, false)
  await addMissingLinks(db, tune.id, currentLinks, links)
}

/**
 * Add the checked tunes of a review: create the new ones, merge the others into their catalog
 * tunes, put them all on a list, and turn on their instruments. It is a single transaction, so
 * a failure leaves nothing behind. Each merge fills what is empty when it is written, whatever
 * the tune held during the review.
 *
 * @throws Error when the plan has no tunes.
 * @throws UnansweredNameError when the review did not know a tune with the name of one to add.
 * @throws TuneGoneError when a tune to merge into was deleted. It says if the list was too.
 * @throws ListGoneError when only the list to add to was deleted.
 */
export async function importTunes(db: CrosstuneDb, plan: ImportPlan): Promise<ImportResult> {
  if (plan.tunes.length === 0) throw new Error(NOTHING_TO_IMPORT)
  return writeTx(db, async () => {
    const unansweredRows = await findUnansweredRows(db, plan)
    if (unansweredRows.length > 0) throw new UnansweredNameError(unansweredRows)
    const isListGone = await isChosenListGone(db, plan.list)
    const userTuneIds = new Set<string>()
    const goneRows: string[] = []
    let added = 0
    let merged = 0
    for (const planned of plan.tunes) {
      if (planned.kind === 'new') {
        const { tuneId, userTuneId } = await createTune(db, planned.tune, planned.userTune)
        await addMissingLinks(db, tuneId, [], planned.links)
        userTuneIds.add(userTuneId)
        added += 1
        continue
      }
      const entry = await liveEntry(db, planned.userTuneId)
      if (!entry) {
        goneRows.push(planned.row)
        continue
      }
      await mergeIntoEntry(db, entry, planned.found, planned.links)
      userTuneIds.add(planned.userTuneId)
      merged += 1
    }
    // Thrown after the loop, so one error names every such row and the list.
    if (goneRows.length > 0) throw new TuneGoneError(goneRows, isListGone)
    if (isListGone) throw new ListGoneError()

    let listId: string | null = null
    if (plan.list.kind === 'new') listId = await createList(db, plan.list.name)
    else if (plan.list.kind === 'existing') listId = plan.list.listId
    const listed = listId === null ? 0 : (await addTunesToList(db, listId, [...userTuneIds])).added
    await turnOnInstruments(db, plan.settingsUserId, plan.turnOn)
    return {
      userTuneIds: [...userTuneIds],
      added,
      merged,
      listId,
      listCreated: plan.list.kind === 'new',
      listed,
    }
  })
}
