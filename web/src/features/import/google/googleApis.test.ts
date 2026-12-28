import { afterEach, expect, it } from 'vitest'
import { fakeGoogle } from '../../../test/fakeGoogle'
import { GOOGLE_PICKER_SCRIPT_URL, GOOGLE_SIGN_IN_SCRIPT_URL, loadGoogleApis } from './googleApis'

const scripts = (url: string) =>
  [...document.querySelectorAll('script')].filter(({ src }) => src === url)

afterEach(() => {
  document.querySelectorAll('script').forEach((script) => script.remove())
  delete window.google
  delete window.gapi
})

it("loads both of Google's scripts once, and tries again after one fails", async () => {
  const failed = loadGoogleApis()
  void loadGoogleApis().catch(() => {})
  expect(scripts(GOOGLE_SIGN_IN_SCRIPT_URL)).toHaveLength(1)
  expect(scripts(GOOGLE_PICKER_SCRIPT_URL)).toHaveLength(1)
  scripts(GOOGLE_PICKER_SCRIPT_URL)[0]!.dispatchEvent(new Event('error'))
  await expect(failed).rejects.toThrow()
  expect(scripts(GOOGLE_PICKER_SCRIPT_URL)).toHaveLength(0)

  const { apis } = fakeGoogle()
  const again = loadGoogleApis()
  window.google = apis.google
  window.gapi = apis.gapi
  for (const url of [GOOGLE_SIGN_IN_SCRIPT_URL, GOOGLE_PICKER_SCRIPT_URL]) {
    scripts(url)[0]!.dispatchEvent(new Event('load'))
  }
  await expect(again).resolves.toEqual(apis.google)
})
