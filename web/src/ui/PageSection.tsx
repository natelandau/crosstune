import { ChevronRight, Plus, type LucideIcon } from 'lucide-react'
import { useId, type ReactNode, type Ref } from 'react'
import { IconButton } from './IconButton'
import { InSectionHeading } from './sectionHeading'
import { HeadingLevelContext, useSubheadingLevel } from './headingLevel'

/**
 * One section of a document page: its heading in the section heading role with the add control
 * trailing, and its content below. Space sets sections apart, never a hairline. `add` replaces
 * the plain add button where adding opens a menu or needs controls of its own. A section inside
 * another heads one level under it.
 */
export function PageSection({
  ref,
  title,
  addLabel,
  addIcon = Plus,
  onAdd,
  add,
  chevron = false,
  children,
}: {
  ref?: Ref<HTMLElement>
  title: string
  addLabel?: string
  /** The add control's icon, such as a pencil once the section has content to edit. */
  addIcon?: LucideIcon
  onAdd?: () => void
  add?: ReactNode
  /** A chevron after the title, for a section whose content opens in full when pressed. */
  chevron?: boolean
  children?: ReactNode
}) {
  const headingId = useId()
  const level = useSubheadingLevel()
  const Heading = `h${level}` as const
  return (
    <section ref={ref} aria-labelledby={headingId} className="pt-8 first:pt-0">
      <div className="flex min-h-11 items-center justify-between gap-3">
        <Heading id={headingId} className="t-heading flex items-center gap-1">
          {title}
          {chevron && <ChevronRight className="text-secondary size-5 shrink-0" aria-hidden />}
        </Heading>
        <InSectionHeading.Provider value={true}>
          {add ??
            (addLabel && onAdd && <IconButton icon={addIcon} label={addLabel} onPress={onAdd} />)}
        </InSectionHeading.Provider>
      </div>
      {children && (
        <HeadingLevelContext value={level}>
          <div className="pt-2">{children}</div>
        </HeadingLevelContext>
      )}
    </section>
  )
}
