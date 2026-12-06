import type { ReactElement } from 'react'
import { RowListNote } from '../../ui/RowList'
import type { TipName } from '../../usage/events'
import { ClaimedTip } from './ClaimedTip'
import { tipCopy } from './tipCopy'
import type { ScreenTip } from './useTip'

/**
 * Put tip `name` in a `RowList` under the row it explains, named for a screen reader by its title.
 * Call it as a function among the list's children while `tip.present`: the list must see the
 * `RowListNote` itself to make room as the card grows.
 * @param tip What `useTip(name, ...)` returned.
 * @param returnFocusRowKey The key of the row the tip explains, which takes focus when the tip is
 *   closed.
 */
export function tipRowListNote({
  name,
  tip,
  returnFocusRowKey,
}: {
  name: TipName
  tip: ScreenTip
  returnFocusRowKey: string | undefined
}): ReactElement {
  return (
    <RowListNote key={name} name={name} label={tipCopy(name, tip.input ?? 'mouse').title}>
      <ClaimedTip
        name={name}
        tip={tip}
        returnFocusRowKey={returnFocusRowKey}
        className="mx-2 my-2"
      />
    </RowListNote>
  )
}
