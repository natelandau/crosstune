import { expect } from 'vitest'
import { encodeTokenPart } from '../test/sessionToken'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { tokenSubject } from './client'

const cases = loadSharedCases<{ payload: string | null }, { subject: string | null }>(
  import.meta.glob('../../../fixtures/token-subject/*.json', { eager: true, import: 'default' }),
  'web',
)

describeSharedCases('token subject shared cases', cases, 6, ({ input, expected }) => {
  const token =
    input.payload === null ? 'header' : `header.${encodeTokenPart(input.payload)}.signature`
  expect(tokenSubject(token)).toBe(expected.subject)
})
