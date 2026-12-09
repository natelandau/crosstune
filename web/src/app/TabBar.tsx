import { motion, useIsPresent } from 'motion/react'
import { useLayoutEffect, useRef, useState, type RefObject } from 'react'
import { useFocusable } from 'react-aria'
import { useStampedDensity } from '../platform/density'
import { Tip, TipTrigger } from '../ui/Tip'
import { DURATION, EASE } from '../theme/motion'
import { destination, type Destination } from '../layout/destinations'
import { useDestination } from '../layout/useDestination'
import { DestinationLink } from '../layout/DestinationLink'
import { RecordControl } from './RecordControl'
import { watchLayout } from '../ui/useElementSize'
import { PHONE_TABS, TAB_BAR } from '../layout/tabs'

function Tab({ id, iconsOnly, tip }: { id: Destination; iconsOnly: boolean; tip: boolean }) {
  const { current } = useDestination()
  const ref = useRef<HTMLAnchorElement>(null)
  const { focusableProps } = useFocusable({ isDisabled: !tip }, ref)
  const spec = destination(id)
  const Icon = spec.icon
  const isCurrent = current === id
  const link = (
    <DestinationLink
      ref={ref}
      triggerProps={focusableProps}
      to={id}
      href={spec.root}
      current={isCurrent}
      className={`t-tab relative flex h-[52px] flex-col items-center justify-center gap-1 px-0.5 transition-colors duration-(--dur-short) ease-(--ease) ${isCurrent ? 'text-on-tint' : 'text-primary'}`}
    >
      {/* One pill shared across the tabs, so choosing a tab slides it there. */}
      {isCurrent && (
        <motion.span
          layoutId="tab-pill"
          aria-hidden
          className="bg-tint absolute inset-0 rounded-(--radius-inner)"
        />
      )}
      {/* A chosen glyph takes the accent, which holds 3:1 on the tint where a label would not. */}
      <Icon
        data-tab-icon
        className={`relative size-[22px] ${isCurrent ? 'text-accent' : ''}`}
        aria-hidden
      />
      {/* The label's natural width, measured while the label itself may be hidden. Drawn from an
          attribute so no second copy of the name is in the text. */}
      <span
        aria-hidden
        data-tab-label-width
        data-label={spec.label}
        className="invisible absolute start-0 top-0 w-0 overflow-hidden whitespace-nowrap after:content-[attr(data-label)]"
      />
      {/* Without room for the words the tab still says them to a screen reader. */}
      <span className={iconsOnly ? 'sr-only' : 'relative'}>{spec.label}</span>
    </DestinationLink>
  )
  // Always under the trigger, so showing icons alone never remounts the link and drops focus.
  return (
    <TipTrigger isDisabled={!tip}>
      {link}
      <Tip>{spec.label}</Tip>
    </TipTrigger>
  )
}

/**
 * Whether the tabs' labels fit the bar side by side, measured from the layout. It reads
 * the bar as it lays out with labels, whatever it shows now, so showing icons alone, which
 * narrows the side inset, never flips the answer back.
 */
function useLabelsFit(
  nav: RefObject<HTMLElement | null>,
  capsule: RefObject<HTMLDivElement | null>,
): boolean {
  const [fit, setFit] = useState(true)
  useLayoutEffect(() => {
    const bar = nav.current
    const tabs = capsule.current
    const area = bar?.parentElement
    const record = bar?.lastElementChild
    const probe = bar?.querySelector<HTMLElement>('[data-tab-bar-inset]')
    if (!bar || !tabs || !area || !probe || !(record instanceof HTMLElement)) return
    const copies = [...tabs.querySelectorAll<HTMLElement>('[data-tab-label-width]')]
    const sides = (style: CSSStyleDeclaration, edge: 'padding' | 'border') =>
      edge === 'padding'
        ? parseFloat(style.paddingInlineStart) + parseFloat(style.paddingInlineEnd)
        : parseFloat(style.borderInlineStartWidth) + parseFloat(style.borderInlineEndWidth)
    const measure = () => {
      const inset = probe.offsetWidth
      const capsuleStyle = getComputedStyle(tabs)
      const room =
        area.clientWidth -
        2 * inset -
        parseFloat(getComputedStyle(bar).columnGap) -
        record.offsetWidth -
        sides(capsuleStyle, 'padding') -
        sides(capsuleStyle, 'border')
      // A long label widens its own tab, so the labels fit while their tabs add up to the room.
      // A tab is as wide as the wider of its label and its icon. Every tab has the same padding
      // and icon, so the first one's stand for all.
      const first = copies[0]?.parentElement
      if (!first) return
      const padding = sides(getComputedStyle(first), 'padding')
      const icon = first.querySelector('[data-tab-icon]')?.getBoundingClientRect().width ?? 0
      const needed = copies.reduce(
        (sum, copy) => sum + Math.max(copy.scrollWidth, icon) + padding,
        0,
      )
      setFit(needed <= room)
    }
    measure()
    // The label copies are zero wide, so only a font swap tells of a change in their widths.
    return watchLayout([area, record, probe, ...copies], measure)
  }, [nav, capsule])
  return fit
}

/**
 * The phone's floating bottom bar: a capsule of four tabs, then the round Record button on its own.
 * Under `AnimatePresence` it sinks below the foot of the screen as a selection bar takes its
 * place and rises back when selecting ends, inert on its way out so nothing there takes a press.
 */
export function TabBar() {
  const present = useIsPresent()
  const nav = useRef<HTMLElement>(null)
  const capsule = useRef<HTMLDivElement>(null)
  const iconsOnly = !useLabelsFit(nav, capsule)
  const density = useStampedDensity()
  const tip = iconsOnly && density !== 'touch'
  return (
    <motion.nav
      ref={nav}
      data-tab-icons-only={iconsOnly || undefined}
      aria-label={TAB_BAR}
      inert={!present}
      initial={{ y: '150%' }}
      animate={{ y: 0 }}
      exit={{ y: '150%', transition: { duration: DURATION.base, ease: EASE } }}
      className="flex items-center gap-2"
    >
      {/* The side inset the bar has while its labels show, resolved to a width whatever its unit. */}
      <span aria-hidden data-tab-bar-inset className="invisible absolute w-(--tab-bar-inset)" />
      {/* Equal tabs while the labels fit; on a narrow phone a long label widens its own tab, and
          with no room for the labels at all the tabs show only their icons, so the bar never
          pushes Record or the page sideways. */}
      <div
        ref={capsule}
        className="bg-surface border-default grid h-[62px] min-w-0 flex-1 grid-cols-[repeat(4,minmax(min-content,1fr))] items-center rounded-(--radius) border px-1"
      >
        {PHONE_TABS.map((id) => (
          <Tab key={id} id={id} iconsOnly={iconsOnly} tip={tip} />
        ))}
      </div>
      <RecordControl shape="circle" />
    </motion.nav>
  )
}
