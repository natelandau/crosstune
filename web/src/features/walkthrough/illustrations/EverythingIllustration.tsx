import { motion, type TargetAndTransition } from 'motion/react'
import type { ReactNode } from 'react'
import { PROVIDER_LABELS } from '../../../constants'
import { formatDuration } from '../../../text/format'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { KeyPill } from '../../../ui/KeyPill'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { keyModeLabel } from '../../tune/keyMode'
import { LYRICS_SECTION } from '../../tune/tuneScreenCopy'
import { useEntered } from '../pageArrival'
import { FEATURED_DETAILS, FEATURED_TUNE, SAMPLE_LINKS, SAMPLE_RECORDING } from '../sample'
import { LYRICS_DETAIL, SCAN, SCAN_DETAIL } from '../walkthroughCopy'
import { SampleLyricLines } from './SampleLyricLines'
import { SampleMediaRow } from './SampleMediaRow'
import { SampleScanSheet } from './SampleScanSheet'
import { SampleCardTile, TuneCard } from './TuneCard'
import { CARD_PANEL } from './tuneCardLayout'

/** Where a piece of the card flies in from. */
type FlyInOrigin = 'leading' | 'trailing' | 'bottomLeading' | 'bottomTrailing'

const { flyInDistance, flyInRise, flyInDrift, flyInTilt } = WALKTHROUGH_MOTION

/** Where each piece waits, faded out, before it flies in. A rising tile leans away from the card's middle. */
const START: Record<FlyInOrigin, TargetAndTransition> = {
  leading: { opacity: 0, x: -flyInDistance, y: 0, rotate: 0 },
  trailing: { opacity: 0, x: flyInDistance, y: 0, rotate: 0 },
  bottomLeading: { opacity: 0, x: -flyInDrift, y: flyInRise, rotate: -flyInTilt },
  bottomTrailing: { opacity: 0, x: flyInDrift, y: flyInRise, rotate: flyInTilt },
}

const ARRIVED: TargetAndTransition = { opacity: 1, x: 0, y: 0, rotate: 0 }

/** Hold a piece off its place until the page arrives, then fly it in at `order` in the card's stagger. */
function FlyIn({
  from,
  order,
  className,
  children,
}: {
  from: FlyInOrigin
  order: number
  className?: string
  children: ReactNode
}) {
  const entered = useEntered()
  return (
    <motion.div
      className={className}
      initial={entered ? false : START[from]}
      animate={entered ? ARRIVED : START[from]}
      transition={{
        duration: WALKTHROUGH_MOTION.arrival,
        ease: WALKTHROUGH_MOTION.arrivalEase,
        delay: order * WALKTHROUGH_MOTION.stagger,
      }}
    >
      {children}
    </motion.div>
  )
}

/** The tune's status, name, details, and key, as the card on the filters page ends. */
function CardHeader() {
  return (
    <div className="flex items-center gap-3 px-1 pb-1">
      <StatusGlyph status={FEATURED_TUNE.status} />
      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="t-screen-title text-primary truncate">{FEATURED_TUNE.name}</span>
        <span className="t-secondary text-secondary truncate">{FEATURED_DETAILS}</span>
      </span>
      <KeyPill
        value={FEATURED_TUNE.key}
        suffix={keyModeLabel(FEATURED_TUNE.key, FEATURED_TUNE.mode).suffix}
        compact
      />
    </div>
  )
}

/**
 * The everything page's drawing: the followed tune's card at full size, filling with what a
 * tune keeps. The links fly in from the trailing edge, the recording from the leading edge, and
 * the scan and lyrics tiles rise from the bottom corners, each in turn, once the page arrives.
 */
export function EverythingIllustration() {
  const links = SAMPLE_LINKS.length
  return (
    <TuneCard>
      <div className="flex flex-col gap-2.5 px-4 py-[18px]">
        <CardHeader />
        <div className={`${CARD_PANEL} px-3 py-0.5`}>
          {SAMPLE_LINKS.map((link, index) => (
            <FlyIn key={link.title} from="trailing" order={index}>
              <div className={`py-[9px] ${index < links - 1 ? 'border-default border-b' : ''}`}>
                <SampleMediaRow
                  title={link.title}
                  detail={PROVIDER_LABELS[link.provider]}
                  length={formatDuration(link.ms)}
                />
              </div>
            </FlyIn>
          ))}
        </div>
        <FlyIn from="leading" order={links} className={`${CARD_PANEL} px-3 py-2.5`}>
          <SampleMediaRow
            title={SAMPLE_RECORDING.title}
            detail={SAMPLE_RECORDING.meta}
            length={formatDuration(SAMPLE_RECORDING.ms)}
            isFilled
          />
        </FlyIn>
        <div className="grid grid-cols-2 items-start gap-2.5">
          <FlyIn from="bottomLeading" order={links + 1}>
            <SampleCardTile title={SCAN} detail={SCAN_DETAIL}>
              <SampleScanSheet />
            </SampleCardTile>
          </FlyIn>
          <FlyIn from="bottomTrailing" order={links + 2}>
            <SampleCardTile title={LYRICS_SECTION} detail={LYRICS_DETAIL}>
              <SampleLyricLines />
            </SampleCardTile>
          </FlyIn>
        </div>
      </div>
    </TuneCard>
  )
}
