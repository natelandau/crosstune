import { ChevronRight } from 'lucide-react'
import { Button as AriaButton } from 'react-aria-components'
import { KeyTileFace } from './KeyTileFace'
import { PRESS } from './press'
import { TAP_AREA } from './tapArea'

/**
 * An item, by its key tile and title, as a button that opens it. Use it above a page's title to
 * name the item the page belongs to, such as a recording's tune. The button takes its name from
 * the title alone.
 */
export function KeyTileButton({
  title,
  keyName,
  onPress,
}: {
  title: string
  /** The item's key; null draws no tile. */
  keyName: string | null
  onPress: () => void
}) {
  return (
    <AriaButton
      onPress={onPress}
      // The full target height on touch, so the tap area never reaches over the title below.
      className={`flex max-w-full items-center gap-2 self-start in-data-[density=touch]:min-h-(--target) ${TAP_AREA} ${PRESS}`}
    >
      {keyName && (
        <span aria-hidden className="contents">
          <KeyTileFace keyName={keyName} size="inline" />
        </span>
      )}
      <span className="t-body truncate font-semibold">{title}</span>
      <ChevronRight className="text-secondary size-4 shrink-0" aria-hidden />
    </AriaButton>
  )
}
