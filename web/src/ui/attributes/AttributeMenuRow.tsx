import { useCallback, useRef, type ReactElement, type ReactNode, type RefObject } from 'react'
import type { MenuTriggerProps } from '../Menu'
import { AttributeRowButton, type RowFace } from './AttributeRowEditor'

/** What a row hands its menu: the row's button, and a ref to anchor what the menu opens. */
export interface RowMenuProps {
  trigger: ReactElement<MenuTriggerProps>
  triggerRef: RefObject<HTMLElement | null>
}

/** Renders the menu of a row that opens one. */
export type RowMenu = (props: RowMenuProps) => ReactNode

function RowMenuSlot({ menu, ...props }: RowMenuProps & { menu: RowMenu }) {
  return menu(props)
}

/** A row that opens a menu rather than an editor. */
export function AttributeMenuRow({
  menu,
  buttonRef,
  ...face
}: RowFace & {
  menu: RowMenu
  /** Also set to the row's button, as on `AttributeRowEditor`. */
  buttonRef?: (button: HTMLButtonElement | null) => void
}) {
  const trigger = useRef<HTMLButtonElement | null>(null)
  const setButton = useCallback(
    (button: HTMLButtonElement | null) => {
      trigger.current = button
      buttonRef?.(button)
    },
    [buttonRef],
  )
  return (
    <RowMenuSlot
      menu={menu}
      trigger={<AttributeRowButton {...face} ref={setButton} />}
      triggerRef={trigger}
    />
  )
}
