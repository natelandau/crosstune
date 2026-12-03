import { Cloud, FileText, ListMusic, Mic, SlidersHorizontal, type LucideIcon } from 'lucide-react'
import {
  FEATURE_CATALOG,
  FEATURE_PRACTICE,
  FEATURE_RECORDINGS,
  FEATURE_SCANS,
  FEATURE_SYNCED_STORAGE,
  RECORDINGS_UNLIMITED,
  STORAGE_FREE,
  STORAGE_PREMIUM,
} from './planCopy'

/** What one plan holds of a feature: all of it, or how much. */
export type Cell = { kind: 'included' } | { kind: 'value'; text: string }

/** One row of the comparison. */
export interface Feature {
  title: string
  /** Shared with the member view's included list where the two name the same feature. */
  icon: LucideIcon
  free: Cell
  premium: Cell
}

const INCLUDED: Cell = { kind: 'included' }
const value = (text: string): Cell => ({ kind: 'value', text })

/** Free beside Premium, for a free plan that holds `recordingLimit` recordings. */
export function comparison(recordingLimit: number): readonly Feature[] {
  return [
    { title: FEATURE_CATALOG, icon: ListMusic, free: INCLUDED, premium: INCLUDED },
    { title: FEATURE_SCANS, icon: FileText, free: INCLUDED, premium: INCLUDED },
    { title: FEATURE_PRACTICE, icon: SlidersHorizontal, free: INCLUDED, premium: INCLUDED },
    {
      title: FEATURE_RECORDINGS,
      icon: Mic,
      free: value(String(recordingLimit)),
      premium: value(RECORDINGS_UNLIMITED),
    },
    {
      title: FEATURE_SYNCED_STORAGE,
      icon: Cloud,
      free: value(STORAGE_FREE),
      premium: value(STORAGE_PREMIUM),
    },
  ]
}
