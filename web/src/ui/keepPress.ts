/**
 * Spread on a control inside a row whose own press does something else, so a press on the
 * control never reaches the row. Other keys still reach the list, so the arrows move on from it.
 */
export const keepPress = {
  onClick: (event: { stopPropagation: () => void }) => event.stopPropagation(),
  onPointerDown: (event: { stopPropagation: () => void }) => event.stopPropagation(),
  onKeyDown: (event: { key: string; stopPropagation: () => void }) => {
    if (event.key === 'Enter' || event.key === ' ') event.stopPropagation()
  },
}
