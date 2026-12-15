import { replace, type RouteObject } from 'react-router'
import { tuneHomePath } from '../layout/tuneHome'
import type * as RecordingRoutes from '../features/recording/recordingRoutes'
import { ListsLayout } from '../features/lists/ListsLayout'
import { RecordingsLayout } from '../features/recordings/RecordingsLayout'
import { isSettingsPage } from '../features/settings/settingsPages'
import {
  legacySettingsGroup,
  savedLocationPath,
  SAVED_LOCATIONS_SEGMENT,
  settingsGroupPath,
} from '../features/settings/settingsPaths'
import {
  CatalogNewTune,
  CatalogTune,
  ListTune,
  RecordingsTune,
  StatsTune,
} from '../features/tune/tuneRoutes'
import { CatalogLayout } from './CatalogLayout'
import { DestinationTracker } from './DestinationTracker'
import { NOT_FOUND } from './notFound'
import { NotFoundPage } from './NotFoundPage'
import { destination } from '../layout/destinations'
import { SIGN_UP_PATH } from '../auth/links'

// Tuner, stats, settings, and the recording page load on first visit, off the startup path; the
// service worker precaches their chunks, so they still open offline.

const recordingPage =
  (name: keyof typeof RecordingRoutes): RouteObject['lazy'] =>
  async () => ({
    Component: (await import('../features/recording/recordingRoutes'))[name],
  })

// Each redirect replaces its entry, so Back never lands on an address that sends it forward again.
const tuneHome: RouteObject['loader'] = ({ params }) => replace(tuneHomePath(params.tuneId))

const SETTINGS = destination('settings')

const knownSettingsPage: RouteObject['loader'] = ({ params }) => {
  if (isSettingsPage(params.page)) return null
  const moved = legacySettingsGroup(params.page)
  return replace(moved ? settingsGroupPath(moved.page, moved.group) : SETTINGS.root)
}

const legacySavedLocation: RouteObject['loader'] = ({ params }) =>
  replace(savedLocationPath(params.placeId ?? ''))

// A literal flag, so a production build drops the gallery's import and never emits its chunk.
const GALLERY: RouteObject[] = import.meta.env.DEV
  ? [
      {
        path: '/gallery',
        lazy: async () => ({
          Component: (await import('../gallery/ComponentGallery')).ComponentGallery,
        }),
      },
    ]
  : []

/**
 * Tab-scoped like native stacks: a tune opened from a list stays in Lists and Back returns to the
 * list. `dev` adds the component gallery, a design review page only a dev server builds or serves.
 */
export function appRoutes(dev: boolean): RouteObject[] {
  return [
    {
      element: <DestinationTracker />,
      children: [
        { path: '/', loader: () => replace(destination('catalog').root) },
        // A signed-in visit here, such as the one right after a sign-up, belongs in the app.
        { path: SIGN_UP_PATH, loader: () => replace('/') },
        ...(dev ? GALLERY : []),
        {
          path: '/catalog',
          // No index route: at the root the outlet is empty, which is what shows the list alone.
          element: <CatalogLayout />,
          children: [
            { path: 'new', element: <CatalogNewTune /> },
            { path: ':tuneId', element: <CatalogTune /> },
            { path: ':tuneId/recordings/:recordingId', lazy: recordingPage('CatalogRecording') },
          ],
        },
        {
          path: '/lists',
          // The layout reads the list and the tune from the address; the outlet holds the tune.
          element: <ListsLayout />,
          children: [
            { index: true, element: null },
            { path: ':listId', element: null },
            { path: ':listId/tunes/:tuneId', element: <ListTune /> },
            {
              path: ':listId/tunes/:tuneId/recordings/:recordingId',
              lazy: recordingPage('ListRecording'),
            },
          ],
        },
        {
          path: '/recordings',
          // No index route: at the root the outlet is empty, which is what shows the list alone.
          // A recording's page sits under its own segment, so it never reads as a tune's id.
          element: <RecordingsLayout />,
          children: [
            { path: 'recording/:recordingId', lazy: recordingPage('RecordingsRecording') },
            { path: ':tuneId', element: <RecordingsTune /> },
          ],
        },
        {
          path: '/tuner',
          lazy: async () => ({
            Component: (await import('../features/tuner/TunerScreen')).TunerScreen,
          }),
        },
        {
          path: '/settings',
          // The layout reads the page from the address; the routes only admit the known ones.
          // Stats and a tune opened from it fill the detail through the outlet.
          lazy: async () => ({
            Component: (await import('../features/settings/SettingsLayout')).SettingsLayout,
          }),
          children: [
            { index: true, element: null },
            {
              path: 'stats',
              lazy: async () => ({
                Component: (await import('../features/stats/StatsPage')).StatsPage,
              }),
            },
            { path: 'stats/tunes/:tuneId', element: <StatsTune /> },
            {
              path: 'stats/tunes/:tuneId/recordings/:recordingId',
              lazy: recordingPage('StatsRecording'),
            },
            { path: `recordings/${SAVED_LOCATIONS_SEGMENT}/:placeId`, element: null },
            { path: 'saved-locations/:placeId', loader: legacySavedLocation },
            { path: ':page', loader: knownSettingsPage, element: null },
          ],
        },
        { path: '/tunes/:tuneId', loader: tuneHome },
        { path: '*', element: <NotFoundPage />, handle: NOT_FOUND },
      ],
    },
  ]
}

export const routes = appRoutes(import.meta.env.DEV)
