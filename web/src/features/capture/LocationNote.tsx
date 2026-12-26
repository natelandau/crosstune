import { useId, type Ref } from 'react'
import { Button } from '../../ui/Button'
import { CONTINUE } from '../../ui/confirmCopy'
import { useSubheadingLevel } from '../../ui/headingLevel'

/**
 * Why the browser is about to ask for location, over the one button that leads to its question.
 * Show it before the first request, in the space of what needs the location.
 */
export function LocationNote({
  title,
  body,
  isAsking,
  onContinue,
  titleRef,
}: {
  title: string
  body: string
  /** Whether the browser is being asked, when another press would ask it again. */
  isAsking: boolean
  onContinue: () => void
  titleRef?: Ref<HTMLHeadingElement>
}) {
  const titleId = useId()
  const Heading = `h${useSubheadingLevel()}` as const
  return (
    <section
      aria-labelledby={titleId}
      className="bg-surface flex flex-col gap-2 rounded-(--radius) p-4"
    >
      <Heading ref={titleRef} id={titleId} className="t-heading">
        {title}
      </Heading>
      <p className="t-secondary text-secondary">{body}</p>
      <div className="flex pt-2">
        <Button
          variant="primary"
          fullWidth
          size="large"
          label={CONTINUE}
          isDisabled={isAsking}
          onPress={onContinue}
        />
      </div>
    </section>
  )
}
