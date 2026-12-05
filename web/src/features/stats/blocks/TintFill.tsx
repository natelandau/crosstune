/**
 * A data color thinned over whatever is under it, for an icon square or a selected chip. Put it
 * first inside a `relative` element and give the content after it `relative`, so it sits on top.
 */
export function TintFill({ color }: { color: string }) {
  return (
    <span
      aria-hidden
      className="pointer-events-none absolute inset-0 rounded-[inherit] opacity-15"
      style={{ background: color }}
    />
  )
}
