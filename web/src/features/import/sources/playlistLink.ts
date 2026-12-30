import { detectProvider } from '../../links/detect'

/** Whether a text is a link to Spotify, whose playlists cannot be imported yet. */
export const isSpotifyLink = (text: string) => detectProvider(text).provider === 'spotify'

/** A service whose playlists can be imported. */
export type PlaylistService = 'apple_music' | 'tidal'

// Hosts match in any case, and paths only as the services write them.
const HOST = /^https?:\/\/(?:www\.|m\.)?([a-z.]+)(\/[^?#]*)/i
const APPLE_MUSIC_PATH = /^(?:\/[a-zA-Z]{2})?\/playlist(?:\/[^/]+)?\/pl\.[a-zA-Z0-9-]+\/?$/
const TIDAL_PATH = /^(?:\/browse)?\/playlist\/[\da-fA-F]{8}-(?:[\da-fA-F]{4}-){3}[\da-fA-F]{12}\/?$/

/**
 * Name the service when a text is one link to a playlist that can be imported, and nothing else.
 * `fixtures/import/README.md` holds the rules for every client.
 */
export function playlistServiceOf(text: string): PlaylistService | null {
  const link = text.trim()
  if (/\s/.test(link)) return null
  const [, host = '', path = ''] = HOST.exec(link) ?? []
  switch (host.toLowerCase()) {
    case 'music.apple.com':
      return APPLE_MUSIC_PATH.test(path) ? 'apple_music' : null
    case 'tidal.com':
    case 'listen.tidal.com':
      return TIDAL_PATH.test(path) ? 'tidal' : null
    default:
      return null
  }
}
