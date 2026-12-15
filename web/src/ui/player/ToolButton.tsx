import type { ReactNode, Ref } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import { PRESS } from '../press'
import { TAP_AREA } from '../tapArea'
import type { ToolCaptionState } from './toolCaption'

type Tone = 'default' | 'changed' | 'loop'

const CIRCLE_TONE: Record<Tone, string> = {
  default: 'bg-field text-primary',
  changed: 'bg-tint text-accent',
  loop: 'bg-(--loop-tint) text-(--loop)',
}

const CAPTION_TONE: Record<Tone, string> = {
  default: 'text-secondary',
  changed: 'text-accent',
  loop: 'text-(--loop)',
}

// An open tool, whose panel is shown or whose toggle is on, wins over every tone above. The
// three styles read the button's `data-open` and `data-ring`. The ring's gap takes the page
// color so it shows no white in the dark theme.
const OPEN_CIRCLE = 'group-data-open:bg-accent-fill group-data-open:text-on-accent-fill'
const OPEN_RING =
  'group-data-ring:ring-accent group-data-ring:ring-1 group-data-ring:ring-offset-2 group-data-ring:ring-offset-(--page-background)'
const OPEN_CAPTION = 'group-data-open:text-accent group-data-open:font-bold'

/**
 * One player tool: an icon on a round field, with its caption under it. A `changed` tool takes
 * the accent and a `loop` tool takes its loop's color. An open tool, `expanded` or `pressed`,
 * fills its circle with the accent, and a ring joins it when it is also changed or a loop.
 * The accessible name is the tool's name, followed by the caption when the caption shows a value.
 * The `ref` lets a panel anchor to it.
 */
export function ToolButton({
  icon,
  name,
  caption,
  state,
  pressed,
  expanded,
  onPress,
  ref,
}: {
  icon: ReactNode
  /** The tool's name, such as `Speed`. */
  name: string
  /** The text under the icon: the name itself at the default, otherwise the tool's value. */
  caption: string
  state: ToolCaptionState
  /** Whether a toggling tool is on. Leave out for a tool that is not a toggle. */
  pressed?: boolean
  /** Whether the tool's panel is open. Leave out for a tool with no panel. */
  expanded?: boolean
  onPress: () => void
  ref?: Ref<HTMLButtonElement>
}) {
  const tone: Tone = typeof state === 'string' ? state : state.kind
  const open = expanded === true || pressed === true
  const ring = open && tone !== 'default'
  const loopColor = typeof state === 'string' ? undefined : state.color
  return (
    <AriaButton
      ref={ref}
      aria-label={caption === name ? name : `${name}, ${caption}`}
      aria-pressed={pressed}
      aria-expanded={expanded}
      onPress={onPress}
      className={`group flex w-full min-w-0 flex-col items-center gap-1.5 rounded-(--radius) select-none ${TAP_AREA} ${PRESS} ${loopColor !== undefined ? 'loop-color' : ''}`}
      data-color={loopColor}
      data-open={open ? '' : undefined}
      data-ring={ring ? '' : undefined}
    >
      <span
        data-tool-circle
        className={`grid size-(--size-large) place-items-center rounded-[50%] [&>svg]:size-5.5 ${CIRCLE_TONE[tone]} ${OPEN_CIRCLE} ${OPEN_RING}`}
      >
        {icon}
      </span>
      {/* A loop's name wraps between words onto a second line, the most the row has room for. */}
      <span
        className={`t-caption line-clamp-2 max-w-full text-center font-semibold ${CAPTION_TONE[tone]} ${OPEN_CAPTION}`}
      >
        {caption}
      </span>
    </AriaButton>
  )
}
