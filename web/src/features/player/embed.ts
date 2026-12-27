import type { LocalRecordingLink } from '../../db/types'
import {
  SLIPPERY_HILL_FILES,
  SLIPPERY_HILL_ORIGIN,
  validSlipperyHillRef,
  youtubeId,
} from '../links/detect'
import { WEB_PROTOCOLS } from '../links/display'
import { VIDEO_HEIGHT_PX } from './playerHeight'

export interface Embed {
  /** A provider page in an iframe, or a plain audio element for a direct file. */
  kind: 'frame' | 'audio'
  src: string
  /** Pixel height, or 'video' for a 200px-tall video player. */
  height: number | 'video'
  allow: string
  sandbox?: string
}

/**
 * The width classes and pixel height of `embed` at its own size: a video player at most a phone
 * wide and centered, anything else across its box.
 */
export function embedSize(embed: Embed): { widthClass: string; heightPx: number } {
  return embed.height === 'video'
    ? { widthClass: 'mx-auto w-full max-w-[356px]', heightPx: VIDEO_HEIGHT_PX }
    : { widthClass: 'w-full', heightPx: embed.height }
}

type EmbeddableLink = Pick<LocalRecordingLink, 'provider' | 'provider_ref' | 'url'>

const SPOTIFY_REF = /^(track|album|episode|playlist):([A-Za-z0-9]+)$/
const TIDAL_REF = /^(track|album|playlist|video):([0-9A-Fa-f-]+)$/
const BANDCAMP_REF = /^(album|track):(\d+)$/
const ARCHIVE_REF = /^[A-Za-z0-9._-]+$/
const SOUNDCLOUD_HOST = /^(?:www\.|m\.)?soundcloud\.com$/

const BASIC_ALLOW = 'autoplay; encrypted-media'
const YOUTUBE_ALLOW = 'autoplay; encrypted-media; picture-in-picture; fullscreen'
const SPOTIFY_ALLOW = 'autoplay; clipboard-write; encrypted-media; fullscreen; picture-in-picture'
const APPLE_ALLOW = 'autoplay *; encrypted-media *'
const APPLE_SANDBOX =
  'allow-forms allow-popups allow-same-origin allow-scripts allow-storage-access-by-user-activation allow-top-navigation-by-user-activation'
const TIDAL_ALLOW =
  'autoplay; encrypted-media; fullscreen; clipboard-write https://embed.tidal.com; web-share'
const TIDAL_SANDBOX =
  'allow-same-origin allow-scripts allow-forms allow-popups allow-popups-to-escape-sandbox'
const ARCHIVE_ALLOW = 'autoplay; encrypted-media; fullscreen'

function parseUrl(raw: string): URL | null {
  try {
    return new URL(raw)
  } catch {
    return null
  }
}

/** The in-app player for a link, or null when the link can only open elsewhere. */
export function embedFor(link: EmbeddableLink, options?: { autoplay?: boolean }): Embed | null {
  const ref = link.provider_ref ?? ''
  const autoplay = options?.autoplay ?? false
  switch (link.provider) {
    case 'youtube': {
      const id = youtubeId(link)
      if (!id) return null
      return {
        kind: 'frame',
        src: `https://www.youtube-nocookie.com/embed/${id}?playsinline=1${autoplay ? '&autoplay=1' : ''}`,
        height: 'video',
        allow: YOUTUBE_ALLOW,
      }
    }
    case 'spotify': {
      const match = SPOTIFY_REF.exec(ref)
      if (!match) return null
      const [, kind, id] = match
      return {
        kind: 'frame',
        src: `https://open.spotify.com/embed/${kind}/${id}`,
        height: 152,
        allow: SPOTIFY_ALLOW,
      }
    }
    case 'apple_music': {
      const url = parseUrl(link.url)
      if (!url || !WEB_PROTOCOLS.has(url.protocol) || url.hostname !== 'music.apple.com') {
        return null
      }
      return {
        kind: 'frame',
        src: `https://embed.music.apple.com${url.pathname}${url.search}`,
        height: 175,
        allow: APPLE_ALLOW,
        sandbox: APPLE_SANDBOX,
      }
    }
    case 'tidal': {
      const match = TIDAL_REF.exec(ref)
      if (!match) return null
      const [, kind, id] = match
      return {
        kind: 'frame',
        src: `https://embed.tidal.com/${kind}s/${id}`,
        height: kind === 'track' ? 120 : kind === 'video' ? 'video' : 150,
        allow: TIDAL_ALLOW,
        sandbox: TIDAL_SANDBOX,
      }
    }
    case 'soundcloud': {
      const url = parseUrl(link.url)
      if (!url || !SOUNDCLOUD_HOST.test(url.hostname)) return null
      return {
        kind: 'frame',
        src: `https://w.soundcloud.com/player/?url=${encodeURIComponent(link.url)}${autoplay ? '&auto_play=true' : ''}`,
        height: 166,
        allow: BASIC_ALLOW,
      }
    }
    case 'bandcamp': {
      const match = BANDCAMP_REF.exec(ref)
      if (!match) return null
      const [, kind, id] = match
      return {
        kind: 'frame',
        src: `https://bandcamp.com/EmbeddedPlayer/${kind}=${id}/size=large/artwork=small/tracklist=false/transparent=true/`,
        height: 120,
        allow: BASIC_ALLOW,
      }
    }
    case 'internet_archive': {
      if (!ARCHIVE_REF.test(ref)) return null
      return {
        kind: 'frame',
        src: `https://archive.org/embed/${ref}`,
        height: 60,
        allow: ARCHIVE_ALLOW,
      }
    }
    case 'slippery_hill': {
      if (!validSlipperyHillRef(ref)) return null
      return {
        kind: 'audio',
        src: `${SLIPPERY_HILL_ORIGIN}${SLIPPERY_HILL_FILES}${ref}`,
        height: 60,
        allow: 'autoplay',
      }
    }
    default:
      return null
  }
}
