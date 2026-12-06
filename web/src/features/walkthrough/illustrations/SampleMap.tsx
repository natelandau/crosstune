import { MAP_CANVAS } from './sampleMapGeometry'

const PARKS = [
  'M0 18C60 30 90 8 150 22C210 36 260 40 334 12L334 0L0 0Z',
  'M210 150C220 110 270 100 334 108L334 150Z',
]
const CREEK = 'M-10 120C50 100 90 128 140 104C190 80 230 70 344 84'
const ROADS = 'M20 -5L120 160M-5 70L340 70M240 -5C228 50 236 100 260 160'
const STREETS = 'M150 0V150M170 0V150M120 40H230M130 96H220'

/**
 * A drawn street map around the sample recording's place: land, two parks, a creek, main roads,
 * and side streets, in color roles. Drawn rather than loaded, so the walkthrough needs no
 * network.
 */
export function SampleMap() {
  return (
    <svg
      viewBox={`0 0 ${MAP_CANVAS.width} ${MAP_CANVAS.height}`}
      preserveAspectRatio="xMidYMid slice"
      className="bg-field block h-full w-full"
      fill="none"
      strokeLinecap="round"
    >
      {PARKS.map((park) => (
        <path key={park} d={park} className="fill-status-known-subtle" />
      ))}
      <path d={CREEK} className="stroke-tint-strong" strokeWidth={9} />
      <path d={ROADS} className="stroke-(--border-strong)" strokeWidth={9} />
      <path d={ROADS} className="stroke-(--page-background)" strokeWidth={6} />
      <path
        d={STREETS}
        className="stroke-(--page-background)"
        strokeWidth={2.5}
        strokeLinecap="butt"
      />
    </svg>
  )
}

/** A map pin, 24 by 30: a teardrop whose tip marks the place, with a hole near its top. */
const PIN_PATH =
  'M12 29C12 29 21 20.6 21 13A9 9 0 0 0 3 13C3 20.6 12 29 12 29Z' +
  'M15.4 12.5A3.4 3.4 0 1 0 8.6 12.5A3.4 3.4 0 1 0 15.4 12.5Z'

/** The map pin in the accent, stretched to its box as the iOS shape fits its frame. */
export function MapPin({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 30"
      preserveAspectRatio="none"
      className={`fill-accent ${className ?? ''}`}
    >
      <path d={PIN_PATH} fillRule="evenodd" />
    </svg>
  )
}
