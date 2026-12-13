import { useRef, type ReactNode, type Ref } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import { FIELD_LABEL, FIELD_VALUE_SHAPE } from '../form/FieldRow'
import { ROW_PRESS } from '../press'
import { AttributeEditor, type AttributeEditorFrame, type PatchSave } from './AttributeEditor'

const ROW_LAYOUT = 'flex min-h-(--target) w-full items-center gap-3 px-4 text-start t-body'
const ROW_SHAPE = `${ROW_PRESS} ${ROW_LAYOUT}`
/**
 * A row in the attributes column: inset, so its tint reads as a rounded shape on the open page. A
 * narrow column sets the label over its value, so the value has the full width, and the two lines
 * clear the row's target height. A wide one sets the value at the trailing edge, on the label's
 * first baseline, with the padding centering a single line in the target height.
 */
const COLUMN_ROW_LAYOUT =
  'mx-2 flex flex-col gap-px rounded-(--radius) px-2 py-1.5 text-start t-body @attributes-wide:min-h-(--target) @attributes-wide:flex-row @attributes-wide:items-baseline @attributes-wide:gap-3 @attributes-wide:py-[calc((var(--target)_-_1.45em)/2)]'
const COLUMN_ROW_SHAPE = `${ROW_PRESS} ${COLUMN_ROW_LAYOUT}`
/** Beside its value, the label takes `t-secondary`'s step. */
const COLUMN_LABEL =
  't-caption text-secondary font-normal break-words @attributes-wide:min-w-0 @attributes-wide:flex-1 @attributes-wide:text-(length:--size-secondary)'
const COLUMN_VALUE =
  'leading-[1.35] break-words @attributes-wide:max-w-[62%] @attributes-wide:text-end'

/** A cell of a grid of attributes: its label over its value, both wrapping. */
const STACKED_SHAPE = `${ROW_PRESS} flex min-h-(--target) w-full flex-col justify-center gap-px rounded-(--radius) px-3 py-1.5 text-start t-body`

/**
 * How a row lays out: `grouped` is the card's row, `column` two wrapping columns on a rounded
 * row, and `stacked` a grid cell with the label over the value.
 */
export type AttributeRowVariant = 'grouped' | 'column' | 'stacked'

interface RowFace {
  label: string
  /** Null when there is no value, which shows `emptyText`. */
  text: string | null
  emptyText: string
  variant: AttributeRowVariant
  /** A grouped row's value wraps onto more lines, never cut short. */
  wraps?: boolean
}

interface RowShape {
  button: string
  label: string
  value: string
  /** The value's color and weight while it holds one. */
  filled: string
}

const SHAPES: Record<AttributeRowVariant | 'groupedWrapping', RowShape> = {
  grouped: {
    button: ROW_SHAPE,
    label: FIELD_LABEL,
    value: FIELD_VALUE_SHAPE,
    filled: 'text-primary',
  },
  groupedWrapping: {
    button: `${ROW_SHAPE} py-2.5`,
    label: FIELD_LABEL,
    value: 'min-w-0 flex-1 text-end break-words',
    filled: 'text-primary',
  },
  column: {
    button: COLUMN_ROW_SHAPE,
    label: COLUMN_LABEL,
    value: COLUMN_VALUE,
    filled: 'text-primary t-num font-medium',
  },
  stacked: {
    button: STACKED_SHAPE,
    label: 't-caption text-secondary break-words',
    value: 'break-words',
    filled: 'text-primary',
  },
}

const shapeOf = ({ variant, wraps }: RowFace): RowShape =>
  SHAPES[variant === 'grouped' && wraps ? 'groupedWrapping' : variant]

function RowText(face: RowFace) {
  const shape = shapeOf(face)
  return (
    <>
      <span className={shape.label}>{face.label}</span>
      <span className={`${shape.value} ${face.text === null ? 'text-secondary' : shape.filled}`}>
        {face.text ?? face.emptyText}
      </span>
    </>
  )
}

/**
 * A row that opens an editor on press, or a menu as a menu's trigger: its label and value,
 * named as one.
 */
export function AttributeRowButton({
  ref,
  onPress,
  'aria-haspopup': hasPopup = onPress ? 'dialog' : undefined,
  'aria-expanded': expanded,
  ...face
}: RowFace & {
  ref?: Ref<HTMLButtonElement>
  /**
   * Left out on a menu's trigger, which the menu presses and which takes its `aria-haspopup`
   * from the menu.
   */
  onPress?: () => void
  'aria-haspopup'?: 'dialog' | 'menu' | boolean
  'aria-expanded'?: boolean
}) {
  return (
    <AriaButton
      ref={ref}
      aria-label={`${face.label}, ${face.text ?? face.emptyText}`}
      aria-haspopup={hasPopup}
      aria-expanded={expanded}
      onPress={onPress}
      className={shapeOf(face).button}
    >
      <RowText {...face} />
    </AriaButton>
  )
}

/**
 * A row that opens its editor on press, and the editor, kept mounted and driven by `isOpen` so
 * its surface animates in and out; its body mounts only while it shows.
 */
export function AttributeRowEditor<P extends object>({
  label,
  text,
  emptyText,
  isOpen,
  variant,
  wraps,
  buttonRef,
  onOpen,
  editor,
  children,
}: RowFace & {
  /** Also set to the row's button, for a screen that moves focus to the row. */
  buttonRef?: (button: HTMLButtonElement | null) => void
  isOpen: boolean
  onOpen: () => void
  editor: Omit<AttributeEditorFrame, 'label' | 'triggerRef' | 'isOpen' | 'children'> & PatchSave<P>
  children: ReactNode
}) {
  const trigger = useRef<HTMLButtonElement>(null)
  return (
    <>
      <AttributeRowButton
        ref={(button) => {
          trigger.current = button
          buttonRef?.(button)
        }}
        label={label}
        text={text}
        emptyText={emptyText}
        variant={variant}
        wraps={wraps}
        onPress={onOpen}
      />
      <AttributeEditor {...editor} label={label} triggerRef={trigger} isOpen={isOpen}>
        {children}
      </AttributeEditor>
    </>
  )
}
