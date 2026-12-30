import { Check } from 'lucide-react'
import { useSubheadingLevel } from '../../../ui/headingLevel'
import { IMPORT_ANOTHER_NOTE, importDoneTitle } from '../importCopy'

/** Says what the import wrote, and that there can be more to import. */
export function DonePage({ added, merged }: { added: number; merged: number }) {
  const Heading = `h${useSubheadingLevel()}` as const
  return (
    <div className="flex flex-col items-center gap-3 px-4 pt-8 pb-4 text-center">
      <span
        className="bg-tint text-accent grid size-14 place-items-center rounded-full"
        aria-hidden
      >
        <Check className="size-7" />
      </span>
      <Heading className="t-heading">{importDoneTitle(added, merged)}</Heading>
      <p className="t-body text-secondary max-w-sm">{IMPORT_ANOTHER_NOTE}</p>
    </div>
  )
}
