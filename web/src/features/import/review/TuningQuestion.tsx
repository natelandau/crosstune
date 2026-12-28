import { ChevronsUpDown } from 'lucide-react'
import { useMemo } from 'react'
import { INSTRUMENTS } from '../../../api/vocabulary'
import { instrumentName } from '../../../domain/instruments'
import { Button } from '../../../ui/Button'
import { FIELD_ROW } from '../../../ui/form/FieldRow'
import { Group } from '../../../ui/form/Group'
import { Menu } from '../../../ui/Menu'
import { PressableRow } from '../../../ui/PressableRow'
import {
  allUseTunings,
  ANOTHER_INSTRUMENT,
  CHANGE,
  changeInstrumentName,
  NO_TUNINGS,
  onlyInstrumentText,
  TUNING_HAS_NO_INSTRUMENT,
  tuningsFoundText,
  tuningsHeader,
  turnsOnText,
  WHICH_INSTRUMENT,
} from '../importCopy'
import { tuningChoices, type AssumedTunings, type TuningAnswer } from './tunings'
import type { ReviewSession } from './useReview'

/**
 * The question about tunings that name no instrument, the instruments that were chosen without
 * one, and the instruments that Add turns on in Settings.
 */
export function TuningQuestion({ review }: { review: ReviewSession }) {
  const { tunings, tuningAnswer, changedInstruments, turnsOn } = review
  const { waiting, assumedTunings } = tunings
  // The groups say so about their own instruments.
  const named = new Set<TuningAnswer | null>([
    waiting.length > 0 ? tuningAnswer : null,
    ...assumedTunings.map(({ instrument }) => changedInstruments.get(instrument) ?? instrument),
  ])
  const others = turnsOn.filter((instrument) => !named.has(instrument))
  return (
    <>
      {waiting.length > 0 && <WaitingTunings review={review} />}
      {assumedTunings.length > 0 && <InstrumentsChosen review={review} />}
      {others.length > 0 && (
        <p className="t-secondary text-secondary px-4 pt-4">{turnsOnText(others)}</p>
      )}
    </>
  )
}

function WaitingTunings({ review }: { review: ReviewSession }) {
  const { tunings, tuningAnswer, answerTunings, turnsOn, played } = review
  const { choices, isAnyPossible } = useMemo(() => tuningChoices(tunings), [tunings])
  const { ask, waiting } = tunings
  const others = INSTRUMENTS.filter((instrument) => !ask.includes(instrument))
  const other = others.find((instrument) => instrument === tuningAnswer) ?? null
  const turnedOn = turnsOn.filter((instrument) => instrument === tuningAnswer)

  const footer = () => {
    if (turnedOn.length > 0) return turnsOnText(turnedOn)
    if (tuningAnswer !== null) return undefined
    return isAnyPossible ? allUseTunings(ask, played) : TUNING_HAS_NO_INSTRUMENT
  }
  return (
    <>
      <div className="px-4 pt-4">
        <p className="t-body font-semibold">{tuningsFoundText(waiting.length)}</p>
        <p className="t-body pt-1">{WHICH_INSTRUMENT}</p>
      </div>
      <Group header={tuningsHeader(waiting.length)} footer={footer()}>
        {choices.map(({ instrument, tunings: found }) => (
          <PressableRow
            key={instrument}
            selected={tuningAnswer === instrument}
            onPress={() => answerTunings(instrument)}
          >
            <InstrumentTunings name={instrumentName(instrument, played)} tunings={found} />
          </PressableRow>
        ))}
        <Menu
          label={ANOTHER_INSTRUMENT}
          choiceMode="single"
          trigger={
            <PressableRow>
              <span className="min-w-0 flex-1 wrap-break-word">{ANOTHER_INSTRUMENT}</span>
              {other && (
                <span className="min-w-0 wrap-break-word">{instrumentName(other, played)}</span>
              )}
              <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
            </PressableRow>
          }
          items={others.map((id) => ({
            id,
            label: instrumentName(id, played),
            checked: id === tuningAnswer,
            onAction: () => answerTunings(id),
          }))}
        />
        <PressableRow selected={tuningAnswer === 'none'} onPress={() => answerTunings('none')}>
          <span className="min-w-0 flex-1 wrap-break-word">{NO_TUNINGS}</span>
        </PressableRow>
      </Group>
    </>
  )
}

function InstrumentsChosen({ review }: { review: ReviewSession }) {
  const { tunings, changedInstruments, changeInstrument, turnsOn, played } = review
  const { assumedTunings } = tunings
  const answerLabel = (answer: TuningAnswer) =>
    answer === 'none' ? NO_TUNINGS : instrumentName(answer, played)
  const answerOf = ({ instrument }: AssumedTunings): TuningAnswer =>
    changedInstruments.get(instrument) ?? instrument
  const rowCount = assumedTunings.reduce((sum, one) => sum + one.rowCount, 0)
  const turnedOn = turnsOn.filter((instrument) =>
    assumedTunings.some((assumed) => answerOf(assumed) === instrument),
  )
  const footer = () => {
    if (assumedTunings.every((assumed) => answerOf(assumed) === assumed.instrument)) {
      return onlyInstrumentText(tunings.assumed, turnedOn)
    }
    return turnedOn.length > 0 ? turnsOnText(turnedOn) : undefined
  }
  return (
    <Group header={tuningsHeader(rowCount)} footer={footer()}>
      {assumedTunings.map((assumed) => {
        const { instrument } = assumed
        const answer = answerOf(assumed)
        return (
          <div key={instrument} className={FIELD_ROW}>
            <InstrumentTunings name={answerLabel(answer)} tunings={assumed.tunings} />
            <Menu
              label={WHICH_INSTRUMENT}
              choiceMode="single"
              trigger={<Button label={CHANGE} name={changeInstrumentName(instrument, played)} />}
              items={[...INSTRUMENTS, 'none' as const].map((id) => ({
                id,
                label: answerLabel(id),
                checked: id === answer,
                onAction: () => changeInstrument(instrument, id),
              }))}
            />
          </div>
        )
      })}
    </Group>
  )
}

function InstrumentTunings({ name, tunings }: { name: string; tunings: readonly string[] }) {
  return (
    <span className="flex min-w-0 flex-1 flex-col py-2">
      <span className="wrap-break-word">{name}</span>
      <span className="t-secondary text-secondary wrap-break-word">{tunings.join(', ')}</span>
    </span>
  )
}
