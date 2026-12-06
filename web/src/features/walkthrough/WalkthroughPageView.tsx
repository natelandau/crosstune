import { motion, useReducedMotionConfig } from 'motion/react'
import type { ReactNode, Ref } from 'react'
import type { WalkthroughPage } from './pages'
import type { WalkthroughLayout } from './useDesktopWalkthrough'
import { riseIn } from './riseIn'
import { ALSO_IN, BODIES, HEADLINES, ILLUSTRATION_LABELS, START_FEATURES } from './walkthroughCopy'

/**
 * One walkthrough page: its headline as the page's h1, then its body and its illustration, read
 * as one image. The last page holds the feature list instead. On a phone the illustration sits
 * above the words; on a desktop window, beside them on the left. `headingRef` lets the frame move
 * focus to the headline after a page change, so a screen reader announces it.
 */
export function WalkthroughPageView({
  page,
  layout,
  illustration,
  headingRef,
}: {
  page: WalkthroughPage
  layout: WalkthroughLayout
  illustration: ReactNode
  headingRef: Ref<HTMLHeadingElement>
}) {
  const desktop = layout === 'desktop'
  if (page === 'start') {
    return (
      <div className={desktop ? 'flex flex-col gap-10' : 'flex flex-col gap-6'}>
        <h1
          ref={headingRef}
          tabIndex={-1}
          data-pane-focus
          className={`t-screen-title ${desktop ? 'text-center' : ''}`}
        >
          {ALSO_IN}
        </h1>
        <StartFeatures layout={layout} />
      </div>
    )
  }
  return (
    // The illustration draws first, as on iOS, while the DOM keeps the reading order: the
    // headline, the body, then the illustration.
    <div className={desktop ? 'grid grid-cols-2 items-center gap-14' : 'flex flex-col gap-3'}>
      <div className="flex flex-col gap-3">
        <h1 ref={headingRef} tabIndex={-1} data-pane-focus className="t-screen-title">
          {HEADLINES[page]}
        </h1>
        <p className="t-body text-secondary">{BODIES[page]}</p>
      </div>
      <div
        role="img"
        aria-label={ILLUSTRATION_LABELS[page]}
        // Grows with the window to about half a laptop window's height, as one scaled drawing.
        className={`[container-type:size] order-first h-(--walkthrough-illustration-height) w-full ${desktop ? '' : 'mb-3'}`}
      >
        <div aria-hidden className="contents">
          {illustration}
        </div>
      </div>
    </div>
  )
}

/**
 * What else Crosstune does, each an icon, a title, and a line, rising in one after another. A
 * list on a phone; three columns on a desktop window, each icon over its words.
 */
function StartFeatures({ layout }: { layout: WalkthroughLayout }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const desktop = layout === 'desktop'
  return (
    <ul className={desktop ? 'grid grid-cols-3 gap-x-12 gap-y-10' : 'flex flex-col gap-5'}>
      {START_FEATURES.map(({ title, line, icon: Icon }, index) => (
        <motion.li
          key={title}
          className={desktop ? 'flex flex-col items-start gap-2' : 'flex items-start gap-3'}
          {...riseIn(index, reduceMotion)}
        >
          <Icon className="text-accent size-6 shrink-0" aria-hidden />
          <div className="flex flex-col gap-0.5">
            <span className="t-heading">{title}</span>
            <span className="t-secondary text-secondary">{line}</span>
          </div>
        </motion.li>
      ))}
    </ul>
  )
}
