import { ArrowUpRight, ChevronRight } from 'lucide-react'
import { useCallback, useRef, type ReactNode, type Ref } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import { CapsuleLabel } from '../Capsule'
import { isWebUrl, openExternal } from '../../platform/openExternal'
import { FIELD_LABEL, FIELD_VALUE_SHAPE } from '../form/FieldRow'
import { IconButton } from '../IconButton'
import { KeyPill } from '../KeyPill'
import { ROW_PRESS } from '../press'
import { AttributeEditor, type AttributeEditorFrame, type PatchSave } from './AttributeEditor'

const ROW_LAYOUT = 'flex min-h-(--target) w-full items-center gap-3 px-4 text-start t-body'
const ROW_SHAPE = `${ROW_PRESS} ${ROW_LAYOUT}`
/** A cell of a grid of attributes: its label over its value, both wrapping. */
const STACKED_SHAPE = `${ROW_PRESS} flex min-h-(--target) w-full flex-col justify-center gap-px rounded-(--radius) px-3 py-1.5 text-start t-body`

/**
 * How a row lays out: `grouped` is the card's row, and `stacked` a grid cell with the label over
 * the value.
 */
export type AttributeRowVariant = 'grouped' | 'stacked'

export interface RowFace {
  label: string
  /** Null when there is no value, which shows `emptyText`. */
  text: string | null
  emptyText: string
  variant: AttributeRowVariant
  /** A grouped row's value wraps onto more lines, never cut short. */
  wraps?: boolean
  /** Ends the row with a chevron, for a row that opens somewhere else. */
  chevron?: boolean
  /** Shows the value as one capsule per name in place of `text`; empty shows `emptyText`. */
  names?: readonly string[]
  /** The value as a screen reader should say it, where `text` reads wrongly aloud, such as "Bb". */
  spokenText?: string
  /** Shows a key as its pill in place of `text`. */
  keyPill?: RowKeyPill
  /** A web address the row opens from a button of its own after it, the rest of the row still
   * opening the editor. `label` names that button. An address that is not an http or https page
   * shows no button. */
  link?: RowLink
}

/** A key a row shows as a pill, with the text that follows the key inside it. */
export interface RowKeyPill {
  value: string
  suffix: string
}

/** A web address a row opens in a new tab, and the accessible name of the button that does. */
export interface RowLink {
  url: string
  label: string
}

interface RowShape {
  button: string
  label: string
  value: string
  /** The box the capsules of a list of names wrap in, on the side the value sits. */
  names: string
  /** The value's color and weight while it holds one. */
  filled: string
}

const TRAILING_NAMES = 'flex min-w-0 flex-1 flex-wrap justify-end gap-1 py-1.5'

const SHAPES: Record<AttributeRowVariant | 'groupedWrapping', RowShape> = {
  grouped: {
    button: ROW_SHAPE,
    label: FIELD_LABEL,
    value: FIELD_VALUE_SHAPE,
    names: TRAILING_NAMES,
    filled: 'text-primary',
  },
  groupedWrapping: {
    button: `${ROW_SHAPE} py-2.5`,
    label: FIELD_LABEL,
    value: 'min-w-0 flex-1 text-end break-words',
    names: TRAILING_NAMES,
    filled: 'text-primary',
  },
  stacked: {
    button: STACKED_SHAPE,
    label: 't-caption text-secondary break-words',
    value: 'break-words',
    names: 'flex flex-wrap gap-1 pt-1',
    filled: 'text-primary',
  },
}

const shapeOf = ({ variant, wraps }: RowFace): RowShape =>
  SHAPES[variant === 'grouped' && wraps ? 'groupedWrapping' : variant]

/** What the row shows: its names, else its text, else the empty text. */
const valueOf = ({ names, text, emptyText }: RowFace): string =>
  (names ? (names.length > 0 ? names.join(', ') : null) : text) ?? emptyText

function RowText(face: RowFace) {
  const shape = shapeOf(face)
  const { names, keyPill } = face
  const value = keyPill ? (
    <span className={shape.value}>
      <KeyPill value={keyPill.value} suffix={keyPill.suffix} />
    </span>
  ) : names && names.length > 0 ? (
    // One capsule per name, wrapping between names and never inside one.
    <span className={shape.names}>
      {names.map((name) => (
        // A name wider than the row wraps inside its capsule, and only then.
        <CapsuleLabel key={name} set wraps className="py-0.5">
          {name}
        </CapsuleLabel>
      ))}
    </span>
  ) : (
    <span
      className={`${shape.value} ${names || face.text === null ? 'text-secondary' : shape.filled}`}
    >
      {valueOf(face)}
    </span>
  )
  return (
    <>
      <span className={shape.label}>{face.label}</span>
      {value}
      {face.chevron && <ChevronRight className="text-secondary size-4 shrink-0" aria-hidden />}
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
  onPressStart,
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
  /** Runs as a press begins, ahead of `onPress`, such as to start loading what the row opens. */
  onPressStart?: () => void
  'aria-haspopup'?: 'dialog' | 'menu' | boolean
  'aria-expanded'?: boolean
}) {
  // Checked here, so no caller can open a script or a local file from a stored address.
  const link = face.link && isWebUrl(face.link.url) ? face.link : undefined
  const button = (
    <AriaButton
      ref={ref}
      aria-label={`${face.label}, ${face.spokenText ?? valueOf(face)}`}
      aria-haspopup={hasPopup}
      aria-expanded={expanded}
      onPress={onPress}
      onPressStart={onPressStart}
      className={`${shapeOf(face).button} ${link ? 'min-w-0 flex-1' : ''}`}
    >
      <RowText {...face} />
    </AriaButton>
  )
  if (!link) return button
  // A sibling of the row's button, never inside it, so each is a control of its own.
  return (
    <div className="flex items-center">
      {button}
      <span className="me-2 shrink-0">
        <IconButton icon={ArrowUpRight} label={link.label} onPress={() => openExternal(link.url)} />
      </span>
    </div>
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
  names,
  spokenText,
  keyPill,
  link,
  buttonRef,
  onOpen,
  onPressStart,
  editor,
  children,
}: RowFace & {
  /**
   * Also set to the row's button, for a screen that moves focus to the row. Pass a stable
   * callback, or the button is detached and attached again on every render.
   */
  buttonRef?: (button: HTMLButtonElement | null) => void
  isOpen: boolean
  onOpen: () => void
  /** Runs as a press on the row begins, such as to start loading the editor's controls. */
  onPressStart?: () => void
  editor: Omit<AttributeEditorFrame, 'label' | 'triggerRef' | 'isOpen' | 'children'> & PatchSave<P>
  children: ReactNode
}) {
  const trigger = useRef<HTMLButtonElement>(null)
  const setButton = useCallback(
    (button: HTMLButtonElement | null) => {
      trigger.current = button
      buttonRef?.(button)
    },
    [buttonRef],
  )
  return (
    <>
      <AttributeRowButton
        ref={setButton}
        label={label}
        text={text}
        emptyText={emptyText}
        variant={variant}
        wraps={wraps}
        names={names}
        spokenText={spokenText}
        keyPill={keyPill}
        link={link}
        onPress={onOpen}
        onPressStart={onPressStart}
      />
      <AttributeEditor {...editor} label={label} triggerRef={trigger} isOpen={isOpen}>
        {children}
      </AttributeEditor>
    </>
  )
}
