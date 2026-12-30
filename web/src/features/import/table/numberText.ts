// A spreadsheet shows no more digits than this, and the ones after it are rounding errors.
const SIGNIFICANT_DIGITS = 15

/**
 * Write a number as a person sees it in a spreadsheet: every digit, with no exponent and no zeros
 * at its end, so `0.1 + 0.2` is `0.3`.
 */
export function numberText(value: number): string {
  if (!Number.isFinite(value)) {
    throw new RangeError(`Expected a finite number to write, got ${value}`)
  }
  // Rounds the exact value, and a tie away from zero.
  const [mantissa = '', exponentText] = Math.abs(value)
    .toExponential(SIGNIFICANT_DIGITS - 1)
    .split('e')
  const digits = mantissa.replace('.', '').replace(/0+$/, '')
  if (digits === '') return '0'

  const wholeLength = Number(exponentText) + 1
  const whole = digits.slice(0, Math.max(wholeLength, 0)).padEnd(wholeLength, '0') || '0'
  const part = digits.slice(Math.max(wholeLength, 0)).padStart(digits.length - wholeLength, '0')
  return `${value < 0 ? '-' : ''}${whole}${part === '' ? '' : `.${part}`}`
}
