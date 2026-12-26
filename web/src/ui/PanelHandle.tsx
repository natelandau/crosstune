import { Button as AriaButton, type ButtonProps } from 'react-aria-components'
import { Grabber } from './Grabber'
import { PRESS } from './press'
import { TAP_AREA } from './tapArea'

/**
 * The bar at the top of a panel with two heights, which a press makes tall, then low again. The
 * panel itself answers a drag.
 */
export function PanelHandle({
  label,
  isExpanded,
  onPress,
}: {
  label: string
  isExpanded: boolean
  onPress: ButtonProps['onPress']
}) {
  return (
    <AriaButton
      aria-label={label}
      aria-expanded={isExpanded}
      onPress={onPress}
      className={`mt-1 flex w-20 justify-center rounded-(--radius-inner) pt-1 pb-2 ${TAP_AREA} ${PRESS}`}
    >
      <Grabber />
    </AriaButton>
  )
}
