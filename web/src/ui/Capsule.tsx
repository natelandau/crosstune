import { X } from 'lucide-react'
import type { ComponentPropsWithoutRef, CSSProperties, ElementType, ReactNode, Ref } from 'react'
import { useHref, useNavigate } from 'react-router'
import {
  Button as AriaButton,
  Link as AriaLink,
  RouterProvider as AriaRouterProvider,
  ToggleButton as AriaToggleButton,
  type ButtonProps as AriaButtonProps,
  type LinkProps as AriaLinkProps,
  type ToggleButtonProps,
} from 'react-aria-components'
import { PRESS } from './press'

interface CapsuleProps extends Omit<
  AriaButtonProps,
  'children' | 'className' | 'aria-label' | 'render'
> {
  /** The accessible name, and the visible text unless `children` gives other content. */
  label: string
  /** Visible content other than the label, such as a glyph and a count; `label` stays the name. */
  children?: ReactNode
  /** The button, or the link when `to` is set. */
  ref?: Ref<HTMLElement>
  /** Masks the whole control, its accessible name included, from session capture. */
  isMasked?: boolean
  /** The filter holds a value. Marks the element with `data-set` so a `FilterRow` can find it. */
  set?: boolean
  /** Renders a token with a trailing remove control. */
  onRemove?: () => void
  removeLabel?: string
  /**
   * Marks a token the keyboard has picked, such as the one a second Backspace removes, with a
   * deeper tint than a set capsule and `aria-current`. Focus stays elsewhere, so a screen reader
   * hears nothing of it: the screen announces the pick itself.
   */
  isCurrent?: boolean
  /** Renders a link to this path, with the capsule's look. */
  to?: string
  /** Makes a toggle: a selected capsule takes the set tone in semibold. */
  isSelected?: boolean
  onChange?: (isSelected: boolean) => void
  /**
   * Draws a toggle as a chart's chip in a data color, such as a measure picker: unfilled at
   * rest, and while selected, a ring in `ring` over `tint`.
   */
  chartColor?: { ring: string; tint: string }
  /**
   * Draws a button or link with a thin outline and no fill, wrapping its text onto more lines
   * when it does not fit: `solid` holds a value, `dashed` offers to add one.
   */
  outline?: 'solid' | 'dashed'
}

// The visual capsule can be shorter than the target; ::after extends the hit area to it.
export const CAPSULE_HIT =
  "relative after:absolute after:inset-x-0 after:top-1/2 after:h-(--target-filter) after:-translate-y-1/2 after:content-['']"
/**
 * A capsule's shape and label size, taller only when its text wraps. The set height keeps a flex
 * row from stretching a capsule to match a taller one beside it.
 */
const CAPSULE_SHAPE =
  't-secondary inline-flex h-fit min-h-(--size-compact) items-center rounded-(--radius-capsule) px-3 py-0.5 text-start [&>svg]:shrink-0'
/**
 * A capsule's shape for text that may not fit its row: as tall as a capsule at least, never wider
 * than its row, and taller only when its text must wrap.
 */
const WRAPPING_SHAPE =
  't-secondary inline-flex min-h-(--size-compact) max-w-full items-center rounded-(--radius-capsule) px-3 text-start wrap-anywhere'
/** A capsule's fill and text with no value set, without its hover. */
const CAPSULE_UNSET_TONE = 'bg-field text-primary'
/** A capsule's fill and text holding a value, without its hover. */
const CAPSULE_SET_TONE = 'bg-tint font-medium text-on-tint'

/** An outlined capsule's shape: as tall as a capsule at least, taller as its text wraps. */
const OUTLINE_SHAPE =
  't-secondary inline-flex min-h-(--size-compact) items-center rounded-(--radius-capsule) px-3 py-1 text-start'
const OUTLINE_TONE: Record<NonNullable<CapsuleProps['outline']>, string> = {
  solid: 'border-default text-primary border font-medium hover:bg-tint-subtle',
  dashed: 'border-strong text-secondary border-[1.5px] border-dashed hover:bg-tint-subtle',
}

const UNSET_TONE = `${CAPSULE_UNSET_TONE} hover:bg-field-hover`
const SET_TONE = `${CAPSULE_SET_TONE} hover:bg-tint-strong`
const PRESSABLE = `${CAPSULE_SHAPE} ${CAPSULE_HIT} ${PRESS} gap-1.5`
const OUTLINE_PRESSABLE = `${OUTLINE_SHAPE} ${CAPSULE_HIT} ${PRESS} gap-1.5`
// The ring is an inset shadow, so the outline stays free for the focus ring. The tint is an image
// over the hover's fill, so a hovered chip keeps both.
const CHART_CHIP = `t-caption text-primary hover:bg-tint-subtle inline-flex min-h-(--size-compact) items-center rounded-(--radius-capsule) px-3 ${CAPSULE_HIT} ${PRESS} data-[selected]:bg-[image:linear-gradient(var(--chip-tint),var(--chip-tint))] data-[selected]:shadow-[inset_0_0_0_var(--chip-ring-width)_var(--chip-ring)]`

export function Capsule({
  label,
  children,
  set,
  isMasked = false,
  onRemove,
  removeLabel,
  isCurrent = false,
  to,
  isSelected,
  onChange,
  chartColor,
  outline,
  ref,
  ...rest
}: CapsuleProps) {
  // A ref to any element fits the button and the link alike, since each is one.
  const buttonRef = ref as Ref<HTMLButtonElement> | undefined
  const name = children === undefined ? undefined : label
  const tone = set ? SET_TONE : UNSET_TONE
  const mask = isMasked ? 'ph-no-capture' : ''
  const look = `${outline ? `${OUTLINE_PRESSABLE} ${OUTLINE_TONE[outline]}` : `${PRESSABLE} ${tone}`} ${mask}`
  if (to !== undefined) {
    return (
      <CapsuleLink
        {...(rest as Omit<AriaLinkProps, 'href'>)}
        ref={ref as Ref<HTMLAnchorElement> | undefined}
        href={to}
        aria-label={name}
        className={look}
      >
        {children ?? label}
      </CapsuleLink>
    )
  }
  if (isSelected !== undefined || onChange) {
    return (
      <AriaToggleButton
        {...(rest as ToggleButtonProps)}
        ref={buttonRef}
        isSelected={isSelected}
        onChange={onChange}
        aria-label={name}
        className={
          chartColor
            ? `${CHART_CHIP} ${mask}`
            : `${mask} ${PRESSABLE} ${UNSET_TONE} data-[selected]:bg-tint data-[selected]:text-on-tint data-[selected]:hover:bg-tint-strongest disabled:opacity-40 data-[selected]:font-semibold`
        }
        {...(chartColor && {
          style: {
            '--chip-ring': chartColor.ring,
            '--chip-tint': chartColor.tint,
          } as CSSProperties,
        })}
      >
        {children ?? label}
      </AriaToggleButton>
    )
  }
  if (!onRemove) {
    return (
      <AriaButton
        {...rest}
        ref={buttonRef}
        aria-label={name}
        data-set={set ? label : undefined}
        className={`${look} disabled:opacity-40`}
      >
        {children ?? label}
      </AriaButton>
    )
  }
  const tokenSet = set || isCurrent
  return (
    <CapsuleLabel
      set={tokenSet}
      wraps
      className={`${mask} ${tokenSet ? 'hover:bg-tint-strong' : 'hover:bg-field-hover'} aria-[current=true]:bg-tint-strong ps-3 pe-0`}
      role="group"
      aria-label={label}
      aria-current={isCurrent || undefined}
      data-set={set ? label : undefined}
    >
      <AriaButton
        {...rest}
        ref={buttonRef}
        className={`${CAPSULE_HIT} ${PRESS} min-h-(--size-compact) min-w-0 py-0.5 text-start`}
      >
        {label}
      </AriaButton>
      <AriaButton
        aria-label={removeLabel}
        onPress={onRemove}
        className={`${CAPSULE_HIT} ${PRESS} inline-flex w-(--target-filter) shrink-0 items-center justify-center self-stretch rounded-(--radius-capsule)`}
      >
        <X className="size-3.5" aria-hidden />
      </AriaButton>
    </CapsuleLabel>
  )
}

type CapsuleLabelProps<E extends ElementType> = {
  /** The element to draw, such as a Motion element for a capsule whose width animates. */
  as?: E
  /** Takes the tone of a capsule holding a value. */
  set?: boolean
  /** Text wider than the row wraps inside the capsule rather than spilling out of it. */
  wraps?: boolean
  className?: string
  children: ReactNode
} & Omit<ComponentPropsWithoutRef<E>, 'as' | 'className' | 'children'>

/**
 * A capsule's look with no control in it, for a drawing of a filter capsule or a token, so a
 * drawing matches the real capsule without rebuilding it from classes.
 */
export function CapsuleLabel<E extends ElementType = 'span'>({
  as,
  set = false,
  wraps = false,
  className = '',
  children,
  ...rest
}: CapsuleLabelProps<E>) {
  const Element: ElementType = as ?? 'span'
  return (
    <Element
      {...rest}
      className={`${wraps ? WRAPPING_SHAPE : CAPSULE_SHAPE} ${set ? CAPSULE_SET_TONE : CAPSULE_UNSET_TONE} ${className}`}
    >
      {children}
    </Element>
  )
}

/** A React Aria link that navigates through the app's router, so it presses like a button. */
function CapsuleLink(props: AriaLinkProps & { ref?: Ref<HTMLAnchorElement> }) {
  const navigate = useNavigate()
  return (
    <AriaRouterProvider navigate={(path) => void navigate(path)} useHref={useHref}>
      <AriaLink {...props} />
    </AriaRouterProvider>
  )
}
