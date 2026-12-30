import type { components } from './schema'
import type { Provider } from './vocabulary'

type Schemas = components['schemas']

export type Change = Schemas['Change']
export type TableName = Change['table']
export type RowRef = Schemas['RowRef']
export type PushResponse = Schemas['PushResponse']
export type PullResponse = Schemas['PullResponse']
export type ChangeResult = PushResponse['results'][number]
export type PullRow = PullResponse['rows'][number]
export type EventsResponse = Schemas['EventsResponse']
export type EventRow = EventsResponse['rows'][number]
export type ResolveResponse = Schemas['ResolveResponse']
export type ResolveBatchResponse = Schemas['ResolveBatchResponse']
export type SearchResponse = Schemas['SearchResponse']
export type SearchGroup = Schemas['SearchGroup']
export type SearchResult = Schemas['SearchResult']
export type PlaceSearchResponse = Schemas['PlaceSearchResponse']
export type ReversePlaceResponse = Schemas['ReversePlaceResponse']
/** A point that place search leans toward. */
export type PlaceHint = { lat: number; lon: number }
export type PlaceResult = Schemas['PlaceResult']
export type MapKitTokenResponse = Schemas['MapKitTokenResponse']
export type SnapshotResponse = Schemas['SnapshotResponse']
export type Problem = Schemas['Problem']

export type EntitlementRow = Schemas['EntitlementRow']
export type TuneRow = Schemas['TuneRow']
export type UserTuneRow = Schemas['UserTuneRow']
export type RecordingLinkRow = Schemas['RecordingLinkRow']
export type PlaceRow = Schemas['PlaceRow']
export type RecordingLoopRow = Schemas['RecordingLoopRow']
export type ScanRow = Schemas['ScanRow']
export type ListRow = Schemas['ListRow']
export type ListItemRow = Schemas['ListItemRow']
export type UserSettingsRow = Schemas['UserSettingsRow']
export type RecordingRow = Schemas['RecordingRow']
export type PlayEventRow = Schemas['PlayEventRow']
export type PracticeSessionRow = Schemas['PracticeSessionRow']
export type ScanViewRow = Schemas['ScanViewRow']
export type StatusChangeRow = Schemas['StatusChangeRow']
export type MeResponse = Schemas['MeResponse']
export type SignedUrl = Schemas['SignedUrl']
export type UploadSlotGrant = Schemas['UploadSlotGrant']
export type DownloadUrl = Schemas['DownloadUrl']
export type PeaksUrl = Schemas['PeaksUrl']
export type UploadSlotRequest = Schemas['UploadSlotRequest']
export type ScanUploadSlotRequest = Schemas['ScanUploadSlotRequest']
export type RegionResponse = Schemas['RegionResponse']
export type PagePosition = Schemas['PagePosition']
export type ReadRequest = Schemas['ReadRequest']
export type ReadResponse = Schemas['ReadResponse']
export type ReadAllowance = Schemas['ReadAllowance']
/** A tune that AI found in a photo or a text. */
export type AIFoundTune = Schemas['FoundTune']
export type PlaylistResponse = Schemas['PlaylistResponse']
/** One track of a playlist. `title` is the service's, with whatever the service adds to it. */
export type PlaylistTrack = PlaylistResponse['tracks'][number]
export type AccountStatus = Schemas['AccountStatus']

export type SnapshotQuery = {
  lat: number
  lon: number
  accuracy_m?: number | null
  width: number
  height: number
  scheme: 'light' | 'dark'
}

export interface SyncApi {
  push(changes: Change[]): Promise<PushResponse>
  pull(since: number): Promise<PullResponse>
  /** A page of plays, practice sessions, scan views, and status changes after the events cursor. */
  events(since: number): Promise<EventsResponse>
  resolveLink(url: string): Promise<ResolveResponse>
  /** Looks up several links in one request, which is never sent again: each one spends the
   * account's hourly allowance of links. */
  resolveLinks(urls: string[], signal: AbortSignal): Promise<ResolveBatchResponse>
  /** Reads one photo page or one text with AI, in a request that is never sent again: each one can
   * spend a read. */
  readTunes(request: ReadRequest, signal: AbortSignal): Promise<ReadResponse>
  /** Reads one part of a playlist, from its start when `position` is null, in a request that is
   * never sent again: the API says itself when to ask once more. */
  readPlaylist(url: string, position: string | null, signal: AbortSignal): Promise<PlaylistResponse>
  /** How many AI reads the account has used and may use. */
  readAllowance(): Promise<ReadAllowance>
  searchRecordings(q: string, providers: Provider[], country: string): Promise<SearchResponse>
  /** Places matching `q`, leaning toward `near` when given. */
  searchPlaces(q: string, near?: PlaceHint): Promise<PlaceSearchResponse>
  /** The place at a point, or null when the server has none there. */
  reversePlace(lat: number, lon: number): Promise<ReversePlaceResponse | null>
  /** A short-lived MapKit JS token for this web origin. Rejects with a 503 `ApiError` when the
   * server has no Maps key. */
  mapKitToken(): Promise<MapKitTokenResponse>
  /** A signed map image URL for a point, with a circle when `accuracy_m` is set. */
  placeSnapshot(query: SnapshotQuery): Promise<SnapshotResponse>
  me(): Promise<MeResponse>
  /** Whether the server deleted the account the token names. Accepts an expired token, so a
   * signed-out device can ask about the kept data it holds. */
  accountStatus(): Promise<AccountStatus>
  /** Which privacy rules apply to the caller. Needs no session, so it works before sign-in. */
  region(): Promise<RegionResponse>
  /** With an Apple code from the web's Apple popup, the API also revokes Sign in with Apple. */
  deleteAccount(options?: DeleteAccountOptions): Promise<void>
  /** Asks the server to re-read the user's purchases, so a new subscription takes effect now. */
  refreshBilling(): Promise<void>
  /** Refunds the first web payment and ends the web subscription. Rejects with a 409 `ApiError`
   * whose `problem.reason` says why a withdrawal was refused. */
  withdraw(): Promise<void>
  requestUploadSlot(recordingId: string, body: UploadSlotRequest): Promise<UploadSlotGrant>
  uploadFinished(recordingId: string): Promise<void>
  retryRecording(recordingId: string): Promise<void>
  /** The revision and start it carries are what the server signed the URL for, which can
   * already be newer than the row this client has pulled. An abort of `signal` stops the
   * request. */
  downloadUrl(recordingId: string, signal?: AbortSignal): Promise<DownloadUrl>
  /** The revision it carries is what the server signed the URL for. */
  peaksUrl(recordingId: string): Promise<PeaksUrl>
  requestScanUploadSlot(scanId: string, body: ScanUploadSlotRequest): Promise<SignedUrl>
  scanUploadFinished(scanId: string): Promise<void>
  /** An abort of `signal` stops the request. */
  scanDownloadUrl(scanId: string, signal?: AbortSignal): Promise<SignedUrl>
  /** PUT bytes to a presigned URL. No bearer token: the signature is the credential. */
  putObject(url: string, blob: Blob, contentType: string): Promise<void>
  /**
   * GET bytes from a presigned URL. No bearer token: the signature is the credential. An abort
   * of `signal` stops the read like its timeout does.
   */
  /** Reads the body into memory unless `readBody` takes the response and stores it elsewhere. */
  getObject(url: string, signal?: AbortSignal, readBody?: ReadBody): Promise<Blob>
}

/** Turns a successful object response into the Blob a download returns. */
export type ReadBody = (response: Response, signal?: AbortSignal) => Promise<Blob>

export interface DeleteAccountOptions {
  appleAuthorizationCode?: string
}
