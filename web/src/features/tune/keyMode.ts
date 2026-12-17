import { MODES, type Mode } from '../../api/vocabulary'
import { MODE_ABBREVIATIONS } from '../../constants'
import { spokenKey } from '../../ui/keyName'

export const isMode = (value: string | null | undefined): value is Mode =>
  MODES.some((mode) => mode === value)

/** A mode worth showing: a real one, and not `other`, which says nothing. */
export const namedMode = (mode: string | null | undefined): mode is string =>
  isMode(mode) && mode !== 'other'

/** A key and mode as a row shows them, and as a screen reader should hear them. */
export function keyModeLabel(
  key: string,
  mode: string | undefined,
): { suffix: string; spoken: string } {
  if (!isMode(mode) || mode === 'other') return { suffix: '', spoken: key }
  return { suffix: MODE_ABBREVIATIONS[mode], spoken: `${key} ${mode}` }
}

/**
 * A Key row's text: the key, then a mode worth showing, such as "D major", or null when it holds
 * neither. `spokenText` reads the key in words, and is left out when there is no key.
 */
export function keyRowText(
  key: string | null | undefined,
  mode: string | null | undefined,
): { text: string; spokenText?: string } | null {
  const shownMode = namedMode(mode) ? mode : null
  if (!key) return shownMode ? { text: shownMode } : null
  const spoken = spokenKey(key)
  return shownMode
    ? { text: `${key} ${shownMode}`, spokenText: `${spoken} ${shownMode}` }
    : { text: key, spokenText: spoken }
}
