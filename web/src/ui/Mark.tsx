/**
 * The bare CT mark, alone on the splash screen or above a screen's heading, as on sign-in. Cropped
 * to its cap height, so an `h-*` class sizes it. The C takes the `brand-secondary` token, so the
 * colorway follows the scheme; the T takes the `brand` token, coral on every surface. Decorative,
 * so hidden from assistive technology: the screen's heading or the document title names the app.
 */
export function Mark({ className = '' }: { className?: string }) {
  return (
    <svg
      viewBox="39 104 434 304"
      aria-hidden="true"
      focusable="false"
      className={`shrink-0 ${className}`}
    >
      <g fill="none" strokeWidth="68" strokeLinecap="round">
        <path d="M191 138 H439 M339 138 V374" stroke="var(--brand)" />
        <path d="M231 367 A118 118 0 1 1 191 138" stroke="var(--brand-secondary)" />
      </g>
      <rect x="191" y="104" width="48" height="68" fill="var(--brand-secondary)" />
    </svg>
  )
}
