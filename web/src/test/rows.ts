import type { ScanFile } from '../db/scans'
import type { RecordingFile } from '../db/recordings'
import type {
  LocalEntitlement,
  LocalPlace,
  LocalPlayEvent,
  LocalScanView,
  LocalPracticeSession,
  LocalRecording,
  LocalRecordingLink,
  LocalScan,
  LocalRecordingLoop,
  LocalTune,
  LocalUserSettings,
  LocalUserTune,
} from '../db/types'
import { DEFAULT_ISOLATE, isolateToPatch } from '../features/player/isolate/isolateSetting'

export function tuneRow(id: string, title: string, extra: Partial<LocalTune> = {}): LocalTune {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    title,
    alternate_titles: [],
    genre: null,
    tune_type: null,
    modes: [],
    composer: null,
    composer_names: [],
    lyrics: null,
    key: null,
    tunings: {},
    part_structure: null,
    time_signature: null,
    is_crooked: false,
    ...extra,
  }
}

export function userTuneRow(
  id: string,
  tuneId: string,
  extra: Partial<LocalUserTune> = {},
): LocalUserTune {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    tune_id: tuneId,
    status: 'known',
    learned_from: null,
    learned_from_names: [],
    learned_on: null,
    notes: null,
    archived_at: null,
    ...extra,
  }
}

export function linkRow(
  id: string,
  tuneId: string,
  extra: Partial<LocalRecordingLink> = {},
): LocalRecordingLink {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    tune_id: tuneId,
    url: 'https://example.com/x',
    provider: 'other',
    provider_ref: null,
    title: null,
    artwork_url: null,
    key: null,
    mode: null,
    tunings: {},
    position: 0,
    ...extra,
  }
}

export function recordingRow(id: string, extra: Partial<LocalRecording> = {}): LocalRecording {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    tune_id: null,
    label: null,
    source: 'microphone',
    origin: 'own',
    origin_url: null,
    notes: null,
    players: null,
    player_names: [],
    source_name: null,
    source_url: null,
    key: null,
    mode: null,
    tunings: {},
    place_name: null,
    place_id: null,
    place_origin: null,
    split_from_id: null,
    split_id: null,
    split_size: null,
    created_by_split_id: null,
    split_completed_id: null,
    place_lat: null,
    place_lon: null,
    place_accuracy_m: null,
    added_at: '2026-01-01T12:00:00.000Z',
    recorded_at: '2026-01-01T12:00:00.000Z',
    recorded_precision: 'time',
    position: 0,
    state: 'ready',
    duration_ms: null,
    playback_mime: null,
    playback_bytes: null,
    error: null,
    trim_start_ms: 0,
    trim_end_ms: null,
    speed_percent: 100,
    pitch_cents: 0,
    source_duration_ms: null,
    playback_start_ms: null,
    playback_end_ms: null,
    playback_rev: null,
    peaks_rev: null,
    is_mono: null,
    ...isolateToPatch(DEFAULT_ISOLATE),
    ...extra,
  }
}

/**
 * The account's oldest recordings, unfiled and accepted by the server. Five fill a free plan, so a
 * plain `recordingRow` beside them does not play on it.
 */
export function oldestRecordings(count = 5): LocalRecording[] {
  return Array.from({ length: count }, (_, i) =>
    recordingRow(`oldest-${i + 1}`, {
      created_at: `2025-01-0${i + 1}T00:00:00.000Z`,
      server_seq: i + 1,
      label: `Oldest ${i + 1}`,
    }),
  )
}

export function recordingFile(id: string, extra: Partial<RecordingFile> = {}): RecordingFile {
  return {
    id,
    blob: null,
    mime: null,
    bytes: 0,
    local_duration_ms: null,
    local_state: 'captured',
    error: null,
    blob_rev: null,
    blob_start_ms: 0,
    peaks: null,
    peaks_rev: null,
    last_chunk_at: null,
    tune_id: null,
    recorded_at: null,
    next_attempt_at: null,
    upload_attempts: 0,
    handoff: null,
    ...extra,
  }
}

export function loopRow(overrides: Partial<LocalRecordingLoop> = {}): LocalRecordingLoop {
  return {
    id: 'loop-1',
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    recording_id: 'rec-1',
    label: null,
    start_ms: 1000,
    end_ms: 3000,
    color: 0,
    ...overrides,
  }
}

export function scanRow(id: string, tuneId: string, extra: Partial<LocalScan> = {}): LocalScan {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 1,
    tune_id: tuneId,
    position: 0,
    width: 600,
    height: 800,
    state: 'ready',
    file_bytes: 1000,
    ...extra,
  }
}

/** A play recorded on this device and not yet pushed, so it has no server_seq. */
export function playEventRow(id: string, extra: Partial<LocalPlayEvent> = {}): LocalPlayEvent {
  return {
    id,
    created_at: '2026-01-01T12:00:00.000Z',
    started_at: '2026-01-01T12:00:00.000Z',
    listened_ms: 30_000,
    context: 'row',
    recording_id: 'rec-1',
    link_id: null,
    list_id: null,
    tune_id: null,
    timed: true,
    service: null,
    opened_externally: false,
    skipped: false,
    repeated: false,
    ...extra,
  }
}

/** A scan view recorded on this device and not yet pushed. */
export function scanViewRow(id: string, extra: Partial<LocalScanView> = {}): LocalScanView {
  return {
    id,
    created_at: '2026-01-01T12:00:00.000Z',
    started_at: '2026-01-01T12:00:00.000Z',
    viewed_ms: 5_000,
    context: 'tune',
    tune_id: 'tune-1',
    list_id: null,
    ...extra,
  }
}

export function scanFile(id: string, blob: Blob, extra: Partial<ScanFile> = {}): ScanFile {
  return {
    id,
    blob,
    origin: 'downloaded',
    error: null,
    next_attempt_at: null,
    upload_attempts: 0,
    ...extra,
  }
}

/** A real JPEG the browser can decode, in one flat color. */
export async function jpegBlob(width: number, height: number, color = '#222'): Promise<Blob> {
  const canvas = new OffscreenCanvas(width, height)
  const context = canvas.getContext('2d')!
  context.fillStyle = color
  context.fillRect(0, 0, width, height)
  return canvas.convertToBlob({ type: 'image/jpeg' })
}

/** A practice session recorded on this device and not yet pushed. */
export function practiceSessionRow(
  id: string,
  extra: Partial<LocalPracticeSession> = {},
): LocalPracticeSession {
  return {
    id,
    created_at: '2026-01-01T12:00:00.000Z',
    started_at: '2026-01-01T12:00:00.000Z',
    duration_ms: 60_000,
    recording_id: 'rec-1',
    tune_id: null,
    loop_ids: [],
    speed_percent: 100,
    pitch_cents: 0,
    isolate: null,
    ...extra,
  }
}

/** A stored entitlements row: a free account with no grant. */
export function entitlementRow(extra: Partial<LocalEntitlement> = {}): LocalEntitlement {
  return {
    id: 'entitlement-1',
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 1,
    premium_source: null,
    premium_expires_at: null,
    auto_renews: false,
    trial_starts_at: null,
    trial_ends_at: null,
    premium_quota_bytes: 10_000,
    paid_grants: [],
    withdraw_until: null,
    withdrawal_used: false,
    free_recording_limit: 5,
    free_quota_bytes: 100_000_000,
    recording_notice_seen_at: null,
    trial_reminder_seen_at: null,
    trial_end_seen_at: null,
    ...extra,
  }
}

export function placeRow(id: string, name: string, extra: Partial<LocalPlace> = {}): LocalPlace {
  return {
    id,
    created_at: '2026-01-01T00:00:00.000Z',
    updated_at: '2026-01-01T00:00:00.000Z',
    deleted_at: null,
    server_seq: 0,
    name,
    lat: 36.66,
    lon: -80.92,
    address: null,
    apple_place_id: null,
    ...extra,
  }
}

export function userSettingsRow(
  id: string,
  extra: Partial<LocalUserSettings> = {},
): LocalUserSettings {
  const at = '2026-09-11T09:00:00.000Z'
  return {
    id,
    created_at: at,
    updated_at: at,
    deleted_at: null,
    server_seq: 1,
    instruments: [],
    audio_quality: 'standard',
    play_first: 'recordings',
    search_providers: [],
    new_tune_genre: null,
    new_tune_status: 'want_to_learn',
    tuner_a4_hz: 440,
    ai_photos_allowed: false,
    ai_text_allowed: false,
    ...extra,
  }
}
