import { motion } from 'motion/react'
import { WALKTHROUGH_STEP_TIMES_MS, WALKTHROUGH_MOTION } from '../../../theme/motion'
import { usePageStepsPassed } from '../useStepsPassed'
import { FEATURED_TUNE, filterProgress, listedTunes, SAMPLE_TUNES } from '../sample'
import { SampleFilterChipBar } from './SampleFilterChipBar'
import { SampleTuneList } from './SampleTuneList'
import { SampleTuneRow } from './SampleTuneRow'

/**
 * The filters page's drawing after `stepsPassed` steps of its timeline: the list from the opening page under its
 * filter chips. The chips turn on in turn and the list narrows to the followed tune, which then
 * grows into the card that the next pages carry.
 */
export function FilterIllustration({ stepsPassed }: { stepsPassed: number }) {
  const { filter, showsCard } = filterProgress(stepsPassed)
  const listed = new Set(listedTunes(filter).map((tune) => tune.name))
  const leave = { duration: WALKTHROUGH_MOTION.departure, ease: WALKTHROUGH_MOTION.departureEase }
  return (
    <div className="flex h-full flex-col gap-2">
      <SampleFilterChipBar filter={filter} />
      <SampleTuneList>
        {SAMPLE_TUNES.map((tune) => (
          <motion.div
            key={tune.name}
            // A row that leaves collapses to no height as it fades, so the rows under it close
            // the gap in the same motion. Hidden once gone, so it is not drawn at all.
            className="overflow-hidden"
            initial={false}
            animate={
              listed.has(tune.name)
                ? { height: 'auto', opacity: 1, visibility: 'visible' }
                : { height: 0, opacity: 0, transitionEnd: { visibility: 'hidden' } }
            }
            transition={leave}
          >
            <SampleTuneRow
              tune={tune}
              isCard={tune.name === FEATURED_TUNE.name && showsCard}
              carriesCard={tune.name === FEATURED_TUNE.name}
            />
          </motion.div>
        ))}
      </SampleTuneList>
    </div>
  )
}

/** Draw the filters page, moving through its steps from when the page shows, read from `clock` (ms). */
export function TimedFilterIllustration({ clock }: { clock: () => number }) {
  return (
    <FilterIllustration
      stepsPassed={usePageStepsPassed(WALKTHROUGH_STEP_TIMES_MS.keyAndTuning, clock)}
    />
  )
}
