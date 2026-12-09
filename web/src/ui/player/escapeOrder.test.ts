import { describe, expect, it } from 'vitest'
import cases from '../../../../fixtures/player/escape-order.json'
import { type EscapeAction, type EscapeState, escapeAction } from './escapeOrder'

type Case = EscapeState & { expect: EscapeAction }

describe('escapeAction', () => {
  it.each(cases as Case[])(
    'renaming $renaming, editing loops $editingLoops, repeating $repeating is $expect',
    ({ expect: expected, ...state }) => {
      expect(escapeAction(state)).toBe(expected)
    },
  )
})
