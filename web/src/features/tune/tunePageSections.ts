import { lyricOpening } from '../lyrics/lyricLines'
import type { TuneView } from './useTune'

/**
 * A part of a tune's page under its title, property buttons, and actions. A part with content
 * has a heading; Lyrics and Scans and Images with none become dashed add buttons, and Recordings
 * the start card. Details and Lists draw their own empty state.
 */
export type TunePageSection =
  | 'recordings'
  | 'startCard'
  | 'lyrics'
  | 'scans'
  | 'addLyrics'
  | 'addScan'
  | 'notes'
  | 'details'
  | 'lists'
  | 'date'

/** What a tune holds, as far as the page's parts depend on it. */
export interface TunePageContent {
  view: TuneView
  /** True when the tune has a recording or a link to list. */
  hasMedia: boolean
  /** Undefined until the scans have read, so Add Scan never shows before a scan does. */
  hasScans: boolean | undefined
}

/**
 * The parts of a tune's page in page order, so every tune shows its parts in the same place: what
 * plays, then what is read, then what is written, then where the tune is filed.
 */
export function tunePageSections({ view, hasMedia, hasScans }: TunePageContent): TunePageSection[] {
  const hasLyrics = lyricOpening(view.tune.lyrics, 1).length > 0
  const sections: TunePageSection[] = [hasMedia ? 'recordings' : 'startCard']
  if (hasLyrics) sections.push('lyrics')
  if (hasScans) sections.push('scans')
  if (!hasLyrics) sections.push('addLyrics')
  if (hasScans === false) sections.push('addScan')
  sections.push('notes', 'details', 'lists', 'date')
  return sections
}
