import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../../test/sharedCases'
import { detectProvider } from './detect'

// The web reads only the service and item ID: it has no URL cleanup and sends every
// pasted link to the API, which cleans it up.
const cases = loadSharedCases<
  { url: string },
  { provider: string; provider_ref: string | null; url: string }
>(
  import.meta.glob('../../../../fixtures/link-detection/*.json', {
    eager: true,
    import: 'default',
  }),
  'web',
)

describeSharedCases('link detection shared cases', cases, 50, ({ input, expected }) => {
  expect(detectProvider(input.url)).toEqual({
    provider: expected.provider,
    provider_ref: expected.provider_ref,
  })
})
