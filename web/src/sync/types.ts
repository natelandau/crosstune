import type {
  AIFoundTune,
  DeleteAccountOptions,
  PlaceHint,
  PlaceResult,
  PlaylistTrack,
  ReadAllowance,
  ReadBody,
  ReadRequest,
  ReversePlaceResponse,
  ResolveResponse,
  SearchGroup,
  SnapshotQuery,
  SyncApi,
} from '../api/types'
import type { Provider } from '../api/vocabulary'

export type { SyncApi }

/** A 429 is its own kind so the caller can show the wait; every other failure is `failed`. */
export type SearchOutcome =
  | { kind: 'ok'; groups: SearchGroup[] }
  | { kind: 'offline' }
  | { kind: 'rate_limited'; retryAfterSeconds: number }
  | { kind: 'failed' }

/** What a service calls a link. Each is null when the service does not say. */
export type LinkNames = Pick<ResolveResponse, 'title' | 'track_title' | 'performer'>

/**
 * What a lookup of several links gave: the names of each link in the order sent. `waitSeconds` is
 * null for a limit that a short wait does not end.
 */
export type LinksOutcome =
  | { kind: 'ok'; links: LinkNames[] }
  | { kind: 'rate_limited'; waitSeconds: number | null }
  | { kind: 'offline' }
  | { kind: 'failed' }

/** The allowance of AI reads that is used up. Free reads never come back. */
export type ReadLimit = 'free' | 'day' | 'month'

/** Why a read of an import failed, where it is known: a time limit, or a connection that was lost. */
export type FailedReadCause = 'timed_out' | 'offline'

/** A read of an import that failed. */
export interface FailedRead {
  kind: 'failed'
  cause?: FailedReadCause
  /** Set when no response came from the API: offline, connection lost, or timed out on the device. */
  hasNoResponse?: true
}

/**
 * What one AI read gave. After `wait`, the same read can be sent again: `waitSeconds` is null when
 * the server did not say when. `unavailable` is for a server where AI reading is off. `unusable`
 * is an answer with no tunes to take, which is counted as a read, and `isRefused` one where AI
 * refused to read. The server does not count a read that is `failed`.
 */
export type AIReadOutcome =
  | { kind: 'ok'; tunes: AIFoundTune[] }
  | { kind: 'unusable'; isRefused?: boolean }
  | { kind: 'wait'; waitSeconds: number | null }
  | { kind: 'limit'; limit: ReadLimit }
  | { kind: 'unavailable' }
  | { kind: 'offline' }
  | FailedRead

/**
 * What one part of a playlist gave. `nextPosition` is where the next part starts, or null for the
 * last part. `name` is the playlist's, which a part asked for with a position does not have.
 * After `wait`, the same part can be asked for again. `not_found` is for a playlist that is
 * private or missing, and `too_slow` for a music service that gave no answer in time.
 */
export type PlaylistOutcome =
  | { kind: 'too_slow' }
  | { kind: 'ok'; name: string | null; tracks: PlaylistTrack[]; nextPosition: string | null }
  | { kind: 'wait'; waitSeconds: number | null }
  | { kind: 'not_found' }
  | { kind: 'unavailable' }
  | { kind: 'offline' }
  | FailedRead

/** Like `SearchOutcome`, plus `unavailable` for a server with no place search configured. */
export type PlaceSearchOutcome =
  | { kind: 'ok'; results: PlaceResult[] }
  | { kind: 'offline' }
  | { kind: 'rate_limited'; retryAfterSeconds: number }
  | { kind: 'unavailable' }
  | { kind: 'failed' }

/** Like `PlaceSearchOutcome`, plus `not_found` for a point with no place. */
export type PlaceReverseOutcome =
  | { kind: 'ok'; place: ReversePlaceResponse }
  | { kind: 'not_found' }
  | { kind: 'offline' }
  | { kind: 'rate_limited'; retryAfterSeconds: number }
  | { kind: 'unavailable' }
  | { kind: 'failed' }

export type SyncStatus = 'idle' | 'syncing' | 'offline' | 'unauthorized' | 'error'

export type TransferStatus = 'idle' | 'transferring' | 'offline' | 'error'

/** How a withdrawal ended. */
export type WithdrawOutcome =
  | 'withdrawn'
  | 'window_closed'
  | 'already_withdrawn'
  /** Refused for another reason, such as no web subscription. */
  | 'refused'
  | 'failed'

export interface SyncEngine {
  sync(): Promise<void>
  /**
   * Sync as `sync` does, and tell whether a pull that began after this call is stored. True as soon
   * as it is, while the rest of the run goes on. False when the run failed or the engine is
   * stopped. Set a time limit, as a slow server can hold it.
   */
  pullLatest(): Promise<boolean>
  status(): SyncStatus
  /** ISO timestamp of the last run that finished clean, or null before the first. */
  lastSyncedAt(): string | null
  /** How many sync runs have started since the engine was made. */
  syncRunsStarted(): number
  /**
   * How many sync runs have ended, failed or not. Runs are serialized, so a run that started
   * after `syncRunsStarted()` read `n` has ended once this reaches `n + 1`. Changes notify
   * `subscribe`.
   */
  syncRunsEnded(): number
  subscribe(listener: (status: SyncStatus) => void): () => void
  /** Run the upload and download passes now, or once more after the run in flight. */
  transfer(): Promise<void>
  transferStatus(): TransferStatus
  subscribeTransfer(listener: (status: TransferStatus) => void): () => void
  /**
   * Pull plays, practice sessions, scan views, and status changes page by page until caught
   * up. Does nothing offline; rejects when a page fails, keeping the pages already stored.
   */
  pullEvents(): Promise<void>
  resolveLink(url: string): Promise<ResolveResponse | null>
  /** Looks up the names of a few links in one request. Never rejects. */
  resolveLinks(urls: string[], signal: AbortSignal): Promise<LinksOutcome>
  /** Sends one photo page or one text to be read by AI, once. Never rejects. */
  readTunes(request: ReadRequest, signal: AbortSignal): Promise<AIReadOutcome>
  /** Reads one part of a playlist, from its start when `position` is null. Never rejects. */
  readPlaylist(url: string, position: string | null, signal: AbortSignal): Promise<PlaylistOutcome>
  /** The account's AI reads, or null offline or when the server does not say. */
  readAllowance(): Promise<ReadAllowance | null>
  searchRecordings(q: string, providers: Provider[], country: string): Promise<SearchOutcome>
  searchPlaces(q: string, near?: PlaceHint): Promise<PlaceSearchOutcome>
  reversePlace(lat: number, lon: number): Promise<PlaceReverseOutcome>
  /** A fresh MapKit JS token, or null offline or when the server cannot issue one. */
  mapKitToken(): Promise<string | null>
  /** A signed map image URL for a point, or null offline or when the server cannot make one. */
  placeSnapshot(query: SnapshotQuery): Promise<string | null>
  /** Fetch one recording's audio now, storing it locally. Null when it cannot be fetched. */
  download(recordingId: string): Promise<Blob | null>
  /** Fetch one recording's waveform now, storing it locally. Null when it cannot be fetched. */
  peaks(recordingId: string): Promise<Uint8Array | null>
  /**
   * Read one recording's audio or one scan's image from the server, storing nothing on this
   * device. Tries once more after a dropped connection or a server error, and rejects when it
   * still cannot be read, offline included, or when `signal` aborts. `readBody` decides where
   * the bytes go, as `SyncApi.getObject` describes.
   */
  fetchFile(
    kind: 'recording' | 'scan',
    id: string,
    signal?: AbortSignal,
    readBody?: ReadBody,
  ): Promise<Blob>
  /** Ask the server to transcode a failed recording again. */
  retry(recordingId: string): Promise<void>
  /** Ask the server to read the account's purchases from the store now. */
  refreshBilling(): Promise<void>
  /**
   * Withdraw from the first web payment for a full refund, then pull until the ended plan is
   * local. A 409 is a refusal, named by the server's reason; `failed` is anything else, offline
   * included.
   */
  withdraw(): Promise<WithdrawOutcome>
  deleteAccount(options?: DeleteAccountOptions): Promise<void>
  /** Called with the engine already stopped when the server says the account is gone. */
  onAccountDeleted(listener: () => void): () => void
  stop(): void
  resume(): void
}
