import type { ReactNode } from 'react'
import type { WalkthroughPage } from '../pages'
import { EverythingIllustration } from './EverythingIllustration'
import { TimedFilterIllustration } from './FilterIllustration'
import { OpeningIllustration } from './OpeningIllustration'
import { TimedPracticeIllustration } from './PracticeIllustration'
import { TimedRecordingIllustration } from './RecordingIllustration'

/** Draws a page's illustration, timing its steps from `clock` (milliseconds). */
export type RenderIllustration = (page: WalkthroughPage, clock: () => number) => ReactNode

/** Draw each page's illustration; a page with no drawing yet draws nothing. */
export const renderWalkthroughIllustration: RenderIllustration = (page, clock) => {
  switch (page) {
    case 'opening':
      return <OpeningIllustration />
    case 'keyAndTuning':
      return <TimedFilterIllustration clock={clock} />
    case 'everything':
      return <EverythingIllustration />
    case 'recording':
      return <TimedRecordingIllustration clock={clock} />
    case 'practice':
      return <TimedPracticeIllustration clock={clock} />
    default:
      return null
  }
}
