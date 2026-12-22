import { useMemo } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { instrumentsFrom } from '../../domain/instruments'
import { useSettingsRow } from './useSettingsRow'

/** Stands in while the settings row has not been read. */
export const NO_INSTRUMENTS: ReadonlySet<Instrument> = new Set()

/** The instruments the user plays, or undefined until the settings row has been read. */
export function useInstruments(enabled = true): ReadonlySet<Instrument> | undefined {
  const row = useSettingsRow(enabled)
  return useMemo(() => (row === undefined ? undefined : instrumentsFrom(row)), [row])
}
