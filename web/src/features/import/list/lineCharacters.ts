/** One web address on a line. Two uses of the same address are two objects. */
export interface LineLink {
  url: string
  /** A Markdown link whose text only says what it leads to, such as "video". */
  isLabel: boolean
}

/**
 * One code point of a line, or one whole web address. An address stands as one character that is
 * not whitespace, a word character, a separator, or a mark.
 */
export interface LineCharacter {
  character: string
  /** The address that stands here, or null for a code point. */
  address: LineLink | null
  /** The Markdown link that this is in the text of. */
  markdownLink: LineLink | null
}

// U+FFFC OBJECT REPLACEMENT CHARACTER
const ADDRESS_CHARACTER = '\ufffc'

export function addressCharacter(
  address: LineLink,
  markdownLink: LineLink | null = null,
): LineCharacter {
  return { character: ADDRESS_CHARACTER, address, markdownLink }
}

export function plainCharacters(text: string): LineCharacter[] {
  return Array.from(text, (character) => ({ character, address: null, markdownLink: null }))
}

export function textOf(characters: readonly LineCharacter[]): string {
  return characters.map(({ character }) => character).join('')
}
