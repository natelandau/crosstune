import { Fragment } from 'react'
import type { TuningPart } from '../../domain/instruments'
import { KeyPill } from '../../ui/KeyPill'
import type { MediaKeyTuningsData } from './keyTunings'

// A dot stays on the line of what it follows, so no line starts with one.
const DOT = '\u00a0·'

// The words a line can break between. An instrument's name is one of them, spaces and all.
function words(parts: TuningPart[]): string[] {
  return parts.flatMap(({ label, text }, at) => {
    const rest = text.split(' ')
    if (at < parts.length - 1) rest[rest.length - 1] += DOT
    return label === null ? rest : [`${label}:`, ...rest]
  })
}

// A box of its own, so a name breaks only when it is wider than a whole line.
const word = (text: string) =>
  text.includes(' ') ? <span className="inline-block">{text}</span> : text

/** The key pill and tunings, as the end of a row's details line. */
export function MediaKeyTunings({ shown: { pill, parts } }: { shown: MediaKeyTuningsData }) {
  const all = words(parts)
  const first = pill ? all[0] : undefined
  const rest = pill ? all.slice(1) : all
  return (
    <>
      {/* One box, so the pill ends a line apart from the word after it only when the two are
          wider than the line. */}
      {pill && (
        <span className="inline-flex max-w-full flex-wrap items-baseline gap-x-1.5">
          <KeyPill {...pill} compact />
          {/* A flex box draws no space between its items. This one is for the row's text. */}
          {first && ' '}
          {first && <span className="min-w-0 wrap-anywhere">{first}</span>}
        </span>
      )}
      {rest.map((text, at) => (
        <Fragment key={at}>
          {(pill || at > 0) && ' '}
          {word(text)}
        </Fragment>
      ))}
    </>
  )
}
