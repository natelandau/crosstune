import {
  ArrowUpDown,
  Gauge,
  ListMusic,
  MonitorSmartphone,
  WifiOff,
  type LucideIcon,
} from 'lucide-react'

import { tabLabel } from '../../layout/tabs'
import { WALKTHROUGH_PAGES, type WalkthroughPage } from './pages'

export const WALKTHROUGH_LABEL = 'Welcome to Crosstune'
export const WELCOME_HEADLINE = 'Welcome to Crosstune'

export const HEADLINES: Record<WalkthroughPage, string> = {
  opening: 'All your tunes in one place',
  keyAndTuning: 'Find a tune by key, tuning, and more',
  everything: 'Everything about a tune',
  recording: 'Record right in Crosstune',
  practice: 'Slow it down. Loop the hard part.',
  start: 'Also in Crosstune',
}

export const BODIES: Record<Exclude<WalkthroughPage, 'start'>, string> = {
  opening: 'Crosstune is the tune list in your case, rebuilt for your devices.',
  keyAndTuning:
    'Each tune keeps its key, mode, type, and the tuning for every instrument you play.',
  everything:
    'Listen to performances from online services within Crosstune, or add your own recordings. Keep scans, lyrics, and more with each tune.',
  recording:
    'Recordings stay with your tune list, not in a separate app. Each one keeps where you played and who you played with.',
  practice:
    'Change the speed or the key, loop sections of the tune, and bring one instrument forward.',
}

/** What a screen reader reads for each page's illustration, which is one element. */
export const ILLUSTRATION_LABELS: Record<Exclude<WalkthroughPage, 'start'>, string> = {
  opening: 'A list of tunes',
  keyAndTuning: 'The tune list narrowing by key, tuning, and status',
  everything: 'A tune with its links, a recording, a scan, and lyrics',
  recording: 'A new recording saved with its place, its players, and its tune',
  practice: 'A recording slowed down, raised in pitch, and looping its B part',
}

export const YOUR_RECORDING = 'Your recording'
export const SCAN = 'Scan'
export const SCAN_DETAIL = 'Written music'
export const LYRICS_DETAIL = 'Verses and chorus'

/** The practice player's pitch change: `+2 semitones`, `-2 semitones`, or `0 semitones`. */
export function semitonesRaised(count: number): string {
  const signed = count > 0 ? `+${count}` : count < 0 ? `-${-count}` : '0'
  return `${signed} semitones`
}

/** The practice player's loops control, lit while a loop repeats. */
export const LOOP_ON = 'Loop on'

export const SKIP = 'Skip'
export const BACK = 'Back'
export const CONTINUE = 'Continue'
export const START = 'Start'
export const ALSO_IN = 'Also in Crosstune'

/** Where the page dots stand, as a screen reader reads them. */
export const pagePosition = (page: WalkthroughPage): string =>
  `Page ${WALKTHROUGH_PAGES.indexOf(page) + 1} of ${WALKTHROUGH_PAGES.length}`

const TUNER_LINE = 'Tune up without leaving the app.'

export const START_FEATURES: readonly { title: string; line: string; icon: LucideIcon }[] = [
  { title: tabLabel('tuner'), line: TUNER_LINE, icon: Gauge },
  {
    title: tabLabel('lists'),
    line: 'Make lists of your tunes and play them like a playlist.',
    icon: ListMusic,
  },
  {
    title: 'Every device',
    line: 'Your tunes sync across all your devices.',
    icon: MonitorSmartphone,
  },
  {
    title: 'Works offline',
    line: 'Take it to a festival with no signal. Your changes sync when you are back online.',
    icon: WifiOff,
  },
  {
    title: 'Import and export',
    line: 'Bring in your tune list and your recordings. Export everything anytime.',
    icon: ArrowUpDown,
  },
]
