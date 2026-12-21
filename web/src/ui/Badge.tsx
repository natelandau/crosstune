/**
 * A short fixed label beside a title, such as "Archived". It is as tall as a compact key pill,
 * stays on one line, and never shrinks. It is not a control.
 */
export function Badge({ children }: { children: string }) {
  return (
    <span className="bg-field t-caption inline-flex h-[22px] shrink-0 items-center rounded-(--radius-capsule) px-2 whitespace-nowrap in-[html[data-density=pointer]]:h-[18px]">
      {children}
    </span>
  )
}
