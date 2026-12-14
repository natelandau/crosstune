import { describe, expect, it } from 'vitest'
import { tuneRowActions, type TuneRow } from './tuneRowMenu'

const noop = () => {}

/** A row with every action it could have; each case takes away what it lacks. */
function row(overrides: Partial<TuneRow> & Pick<TuneRow, 'kind'>): TuneRow {
  return {
    pinned: false,
    onPin: noop,
    onAddToRecordings: noop,
    onShare: noop,
    onCopyLink: noop,
    onRemove: noop,
    ...overrides,
  }
}

const ids = (actions: { id: string }[]) => actions.map((action) => action.id)

describe('the More menu', () => {
  it.each([
    {
      name: 'a recording',
      row: row({ kind: 'recording' }),
      expected: ['play-first-in-lists', 'share'],
    },
    {
      name: 'a recording this browser cannot share',
      row: row({ kind: 'recording', onShare: undefined }),
      expected: ['play-first-in-lists'],
    },
    {
      name: 'a recording the plan does not play',
      row: row({ kind: 'recording', onPin: undefined }),
      expected: ['share'],
    },
    {
      name: 'an importable link',
      row: row({ kind: 'link' }),
      expected: ['play-first-in-lists', 'add-to-recordings', 'share', 'copy-link'],
    },
    {
      name: 'a link whose audio cannot be saved',
      row: row({ kind: 'link', onAddToRecordings: undefined }),
      expected: ['play-first-in-lists', 'share', 'copy-link'],
    },
    {
      name: 'a pinned link',
      row: row({ kind: 'link', pinned: true, onAddToRecordings: undefined }),
      expected: ['share', 'copy-link'],
    },
    {
      name: 'a pinned recording',
      row: row({ kind: 'recording', pinned: true }),
      expected: ['share'],
    },
  ])('gives $name the items that apply to it', ({ row: given, expected }) => {
    expect(ids(tuneRowActions(given).more ?? [])).toEqual(expected)
  })
})

describe('the context menu', () => {
  it.each([
    {
      name: 'an importable link',
      row: row({ kind: 'link' }),
      expected: ['play-first-in-lists', 'add-to-recordings', 'share', 'copy-link', 'remove'],
    },
    {
      name: 'a recording',
      row: row({ kind: 'recording' }),
      expected: ['play-first-in-lists', 'share', 'remove'],
    },
    {
      name: 'a pinned recording, which offers no pin',
      row: row({ kind: 'recording', pinned: true }),
      expected: ['share', 'remove'],
    },
    {
      name: 'a locked recording with nothing to share',
      row: row({ kind: 'recording', onPin: undefined, onShare: undefined }),
      expected: ['remove'],
    },
  ])('holds every action of $name, with Remove last and in red', ({ row: given, expected }) => {
    const { menu } = tuneRowActions(given)
    expect(ids(menu)).toEqual(expected)
    expect(menu.at(-1)?.tone).toBe('danger')
  })

  it.each([
    { name: 'a link', row: row({ kind: 'link' }) },
    { name: 'a recording', row: row({ kind: 'recording' }) },
  ])('offers the pin of $name once', ({ row: given }) => {
    const pins = tuneRowActions(given).menu.filter((action) => action.id.startsWith('play-first'))
    expect(pins).toHaveLength(1)
  })
})

describe('tuneRowActions', () => {
  it.each([
    { name: 'a link', row: row({ kind: 'link' }) },
    { name: 'a recording', row: row({ kind: 'recording' }) },
  ])(
    "ends the pointer's More with Remove, and leaves it out of the touch More, on $name",
    ({ row: given }) => {
      const { more = [], hoverMore = [] } = tuneRowActions(given)
      expect(ids(hoverMore)).toEqual([...ids(more), 'remove'])
      expect(hoverMore.at(-1)?.tone).toBe('danger')
      expect(ids(more)).not.toContain('remove')
    },
  )

  it.each([
    { name: 'a link', row: row({ kind: 'link' }), expected: ['play-first'] },
    { name: 'a recording', row: row({ kind: 'recording' }), expected: ['play-first'] },
    { name: 'a pinned link', row: row({ kind: 'link', pinned: true }), expected: [] },
    { name: 'a pinned recording', row: row({ kind: 'recording', pinned: true }), expected: [] },
  ])('offers Play First on hover and the leading swipe of $name', ({ row: given, expected }) => {
    const { hover = [], leading = [] } = tuneRowActions(given)
    expect(ids(hover)).toEqual(expected)
    expect(ids(leading)).toEqual(expected)
  })
})
