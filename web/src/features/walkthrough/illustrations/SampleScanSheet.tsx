import { FEATURED_TUNE } from '../sample'

/** The drawing's own coordinate space, scaled to fit whatever room the sheet has. */
const CANVAS = { width: 120, height: 64 }
/** The top line of each staff. */
const STAFF_TOPS = [18, 44]
const STAFF_LINE_GAP = 3.2
/**
 * Each note's height on its staff in half line gaps above the bottom line. Each staff starts at
 * a different point in the list, so the two read as different bars.
 */
const PITCHES = [3, 5, 4, 2, 1, 3, 5, 6, 4, 3, 2, 4, 5, 3, 1, 2]
const GROUPS_PER_STAFF = 4
const NOTES_PER_GROUP = 4

interface Music {
  staves: string
  stems: string
  beams: string
  heads: { x: number; y: number }[]
}

function music(): Music {
  const drawn: Music = { staves: '', stems: '', beams: '', heads: [] }
  STAFF_TOPS.forEach((top, staff) => {
    for (let line = 0; line < 5; line++) {
      const y = top + line * STAFF_LINE_GAP
      drawn.staves += `M2 ${y}H${CANVAS.width - 2}`
    }
    const bottomLine = top + 4 * STAFF_LINE_GAP
    for (let group = 0; group < GROUPS_PER_STAFF; group++) {
      const stemXs: number[] = []
      for (let note = 0; note < NOTES_PER_GROUP; note++) {
        const x = 10 + group * 27 + note * 6
        const pitch = PITCHES[(group * NOTES_PER_GROUP + note + staff * 3) % PITCHES.length] ?? 0
        const y = bottomLine - (pitch * STAFF_LINE_GAP) / 2
        drawn.heads.push({ x, y })
        drawn.stems += `M${x + 1.7} ${y}V${top - 3}`
        stemXs.push(x + 1.7)
      }
      drawn.beams += `M${stemXs[0]} ${top - 2.4}H${stemXs[stemXs.length - 1]}`
    }
  })
  return drawn
}

const MUSIC = music()

/**
 * A drawn sheet of written music, the scan tile's picture on the tune card: the followed tune's
 * title over two staves of beamed eighth notes, in color roles so it takes either appearance.
 */
export function SampleScanSheet() {
  return (
    <div className="bg-page border-default h-full rotate-[-2deg] rounded-(--radius-inner) border px-2 py-1.5">
      <svg
        viewBox={`0 0 ${CANVAS.width} ${CANVAS.height}`}
        preserveAspectRatio="xMidYMid meet"
        className="h-full w-full"
      >
        <text
          x={CANVAS.width / 2}
          y={5}
          textAnchor="middle"
          dominantBaseline="central"
          fontSize={7}
          className="fill-text-primary font-serif"
        >
          {FEATURED_TUNE.name}
        </text>
        <path d={MUSIC.staves} className="stroke-text-tertiary" strokeWidth={0.5} fill="none" />
        <path d={MUSIC.stems} className="stroke-text-primary" strokeWidth={0.7} fill="none" />
        <path d={MUSIC.beams} className="stroke-text-primary" strokeWidth={1.6} fill="none" />
        {MUSIC.heads.map(({ x, y }) => (
          <ellipse
            key={`${x} ${y}`}
            cx={x}
            cy={y}
            rx={1.8}
            ry={1.4}
            className="fill-text-primary"
          />
        ))}
      </svg>
    </div>
  )
}
