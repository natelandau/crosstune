import { haptic } from '../../ui/feedback'
import type { MenuEntry } from '../../ui/Menu'
import { NONE_CHOICE } from './attributeCopy'

/**
 * A choice per value in `values`, after None, which clears the field. The stored value carries
 * the check; one not in the list leaves every choice unchecked.
 * @param options.label Each value's label, the value itself when left out.
 * @param options.withNone False for a field that always holds a value, which has no None.
 */
export function choices<V extends string>(
  current: string,
  values: readonly V[],
  pick: (value: V | '') => void,
  {
    label = (value: V) => value,
    withNone = true,
  }: { label?: (value: V) => string; withNone?: boolean } = {},
): MenuEntry[] {
  const choice = (id: string, text: string, value: V | ''): MenuEntry => ({
    id,
    label: text,
    checked: current === value,
    onAction: () => {
      if (current === value) return
      haptic()
      pick(value)
    },
  })
  return [
    ...(withNone ? [choice('none', NONE_CHOICE, '')] : []),
    ...values.map((value) => choice(`choice:${value}`, label(value), value)),
  ]
}
