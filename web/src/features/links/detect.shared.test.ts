import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../../test/sharedCases'
import { detectProvider } from './detect'
import { normalizeUrl } from './normalizeUrl'

// `url` is the address the API stores. The web cleans an address only to compare it with stored
// ones, and still sends every pasted link to the API as it is.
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
  const { provider, provider_ref } = detectProvider(input.url)
  expect({ provider, provider_ref, url: normalizeUrl(input.url, provider, provider_ref) }).toEqual(
    expected,
  )
})
