import { MODES, type Mode } from '../../api/vocabulary'
import { MODE_ABBREVIATIONS } from '../../constants'
import type { RowKeyPill } from '../../ui/attributes/AttributeRowEditor'
import { spokenKey } from '../../ui/keyName'

export const isMode = (value: string | null | undefined): value is Mode =>
  MODES.some((mode) => mode === value)

/** A mode worth showing: a real one, and not `other`, which says nothing. */
export const namedMode = (mode: string | null | undefined): mode is Exclude<Mode, 'other'> =>
  isMode(mode) && mode !== 'other'

/** A key and mode as a row shows them, and as a screen reader should hear them. */
export function keyModeLabel(
  key: string,
  mode: string | null | undefined,
): { suffix: string; spoken: string } {
  const spoken = spokenKey(key)
  if (!namedMode(mode)) return { suffix: '', spoken }
  return { suffix: MODE_ABBREVIATIONS[mode], spoken: `${spoken} ${mode}` }
}

/** A key as a row's pill, followed by a mode worth showing. */
export const keyPill = (key: string, mode: string | null | undefined): RowKeyPill => ({
  value: key,
  suffix: keyModeLabel(key, mode).suffix,
})

/**
 * A Key row's text: the key, then a mode worth showing, such as "D major", or null when it holds
 * neither. `spokenText` reads the key in words, and `keyPill` shows it as a pill in place of
 * `text`; both are left out when there is no key.
 */
export function keyRowText(
  key: string | null | undefined,
  mode: string | null | undefined,
): { text: string; spokenText?: string; keyPill?: RowKeyPill } | null {
  const shownMode = namedMode(mode) ? mode : null
  if (!key) return shownMode ? { text: shownMode } : null
  const spoken = spokenKey(key)
  const pill = keyPill(key, mode)
  return shownMode
    ? { text: `${key} ${shownMode}`, spokenText: `${spoken} ${shownMode}`, keyPill: pill }
    : { text: key, spokenText: spoken, keyPill: pill }
}
