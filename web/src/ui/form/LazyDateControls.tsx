import { lazy, Suspense, type ComponentType } from 'react'
import { SOMETHING_WENT_WRONG } from '../useAction'

/** Holds about a date grid's height while the controls load, so the editor barely moves. */
function DateControlsLoading() {
  return <div aria-hidden className="min-h-80" />
}

function DateControlsLoadFailed() {
  return (
    <p role="alert" className="text-secondary p-4">
      {SOMETHING_WENT_WRONG}
    </p>
  )
}

/**
 * Load a date control the first time an editor shows it. The calendar and its typed field weigh
 * enough to push the main file past the service worker's precache limit, and only a date editor
 * needs them. A failed import, as when a tab left
 * open across a deploy asks for a file that is gone, shows a failure in the editor instead.
 */
function lazyDateControl<Props extends object>(
  name: string,
  load: () => Promise<ComponentType<Props>>,
) {
  const Loaded = lazy(() =>
    load().then(
      (component) => ({ default: component }),
      (error: unknown) => {
        // No error boundary sits above the editors, so a thrown import would unmount the app.
        console.warn(`date controls: could not load ${name}; expected its chunk to import`, error)
        return { default: DateControlsLoadFailed as ComponentType<Props> }
      },
    ),
  )
  return function LazyDateControl(props: Props) {
    return (
      <Suspense fallback={<DateControlsLoading />}>
        <Loaded {...props} />
      </Suspense>
    )
  }
}

/** Starts `load` on the first call and returns that same import on every later one. */
function loadOnce<Module>(load: () => Promise<Module>): () => Promise<Module> {
  let started: Promise<Module> | null = null
  return () => (started ??= load())
}

const loadDayCalendar = loadOnce(() => import('./DateCalendar'))
const loadPeriodGrids = loadOnce(() => import('./MonthYearGrid'))

/**
 * Start loading the date controls, for a press on a row that opens a date editor, so they are
 * usually ready by the time the editor shows.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function preloadDateControls(): void {
  for (const load of [loadDayCalendar, loadPeriodGrids]) {
    // A failed import is reported when its control shows, which awaits this same import.
    load().catch(() => undefined)
  }
}

/** `DateCalendar`, loaded the first time a date editor shows it. */
export const DateCalendar = lazyDateControl('DateCalendar', () =>
  loadDayCalendar().then((module) => module.DateCalendar),
)

/** `MonthGrid`, loaded the first time a date editor shows it. */
export const MonthGrid = lazyDateControl('MonthGrid', () =>
  loadPeriodGrids().then((module) => module.MonthGrid),
)

/** `YearGrid`, loaded the first time a date editor shows it. */
export const YearGrid = lazyDateControl('YearGrid', () =>
  loadPeriodGrids().then((module) => module.YearGrid),
)
