import type { ReactNode } from 'react'
import { KeyPill } from '../../../ui/KeyPill'
import type { StatsTune } from '../types'

/**
 * A tune's key chip as a `RankedRow` mark, so every ranked list of tunes marks them alike. None
 * for a tune with no key.
 */
export function tuneKeyMark(tune: StatsTune | undefined): ReactNode {
  return tune?.key ? <KeyPill value={tune.key} compact /> : undefined
}
