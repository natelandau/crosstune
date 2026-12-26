import { expect, test } from '@playwright/test'
import type { components } from '../src/api/schema'
import { fakeMapKit } from './fakeMapKit'
import {
  escapeRegExp,
  expectSynced,
  openRecordingPage,
  openTab,
  playRecording,
  recordingAttribute,
  recordingPage,
  recordUnfiled,
  renameRecording,
  showDetails,
  signIn,
  unique,
} from './helpers'
import { PLAYER_REGION } from '../src/features/player/playerCopy'
import { PAUSE } from '../src/features/player/transportCopy'
import { FIND_A_PLACE } from '../src/features/recording/location/locationEditorCopy'
import { ADD_LOCATION } from '../src/features/recording/recordingPageCopy'
import {
  LOCATION_LABEL,
  MAP_VIEW,
  pickLocationName,
  SHOW_RECORDINGS_AS,
} from '../src/features/recordings/recordingsCopy'
import { DONE } from '../src/ui/confirmCopy'

// The Stop button pulses continuously while recording, so Playwright's actionability
// check never sees it stable. Reduced motion turns the pulse off.
test.use({ reducedMotion: 'reduce' })

// Far from the places of the other specs, which share this user, so its pin never joins theirs.
const HALL = {
  title: 'Brunswick Ballroom',
  subtitle: 'Melbourne, Australia',
  name: 'Brunswick Ballroom',
  address: '314 Sydney Rd, Brunswick VIC 3056, Australia',
  kind: 'venue',
  lat: -37.7689,
  lon: 144.9614,
}

test('finds a recording by its place on the map and plays it there', async ({ page }) => {
  await signIn(page)
  await fakeMapKit(page)
  await page.route('**/v1/places/search**', (route) => route.fulfill({ json: { results: [HALL] } }))

  // Long enough to still be playing when the player is checked.
  await openRecordingPage(await recordUnfiled(page, 5))
  const name = unique('Map recording')
  await renameRecording(page, name)
  await showDetails(page)

  // The browser's own copy outlasts a reload, so only the API's answer shows it took the location.
  const pushed = page.waitForResponse(
    (response) =>
      new URL(response.url()).pathname === '/v1/sync/push' &&
      (response.request().postData() ?? '').includes(HALL.name),
  )
  await recordingPage(page).getByRole('button', { name: ADD_LOCATION, exact: true }).click()
  const editor = page.getByRole('dialog', { name: LOCATION_LABEL, exact: true })
  await editor.getByRole('searchbox', { name: FIND_A_PLACE, exact: true }).fill(HALL.name)
  await editor
    .getByRole('option', { name: pickLocationName(HALL.title, HALL.subtitle), exact: true })
    .click()
  await editor.getByRole('button', { name: DONE, exact: true }).click()
  await expect(editor).toHaveCount(0)
  await expect(recordingAttribute(page, LOCATION_LABEL, HALL.name)).toBeVisible()
  const { results } = (await (await pushed).json()) as components['schemas']['PushResponse']
  expect(results).toContainEqual(
    expect.objectContaining({ table: 'recordings', status: 'applied' }),
  )

  await openTab(page, 'recordings')
  const mapView = page
    .getByRole('radiogroup', { name: SHOW_RECORDINGS_AS, exact: true })
    .getByRole('radio', { name: MAP_VIEW, exact: true })
  await mapView.click()
  // A pin is named for its place, then for how many recordings it has.
  const pin = page.getByRole('button', { name: new RegExp(`^${escapeRegExp(HALL.name)}, `) })
  await pin.click()

  const place = page.getByRole('region', { name: HALL.name, exact: true })
  await playRecording(place.getByRole('row').filter({ hasText: name }))
  await expect(
    page
      .getByRole('region', { name: PLAYER_REGION })
      .getByRole('button', { name: PAUSE, exact: true }),
  ).toBeVisible()
  await expect(place).toBeVisible()

  await page.reload()
  await expectSynced(page)
  await expect(mapView).toBeChecked()
  await expect(pin).toBeVisible()
})
