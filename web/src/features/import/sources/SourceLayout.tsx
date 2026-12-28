import type { ReactNode } from 'react'
import { HOW_IT_WORKS } from '../importCopy'
import { ImportHelp } from '../ImportHelp'

/**
 * The page of a source on a large screen: what the person gives, and beside it how the import
 * goes. In a narrow window the steps go under it.
 */
export function SourceLayout({
  intro,
  steps,
  tip,
  help,
  children,
}: {
  /** What the source takes. */
  intro: string
  /** In a fixed order, as nothing else tells one from another. */
  steps: readonly ReactNode[]
  tip: string
  help: { label: string; href: string }
  children: ReactNode
}) {
  return (
    <div className="@container">
      <p className="t-body text-secondary px-4">{intro}</p>
      <div className="flex flex-col gap-x-6 @2xl:flex-row">
        <div className="min-w-0 flex-1">{children}</div>
        <section className="shrink-0 pt-6 @2xl:w-72">
          <h3 className="t-body px-4 font-semibold">{HOW_IT_WORKS}</h3>
          <ol className="t-body list-decimal space-y-3 ps-9 pe-4 pt-3">
            {steps.map((step, index) => (
              <li key={index}>{step}</li>
            ))}
          </ol>
          <p className="t-secondary text-secondary px-4 pt-4">{tip}</p>
          <ImportHelp {...help} />
        </section>
      </div>
    </div>
  )
}
