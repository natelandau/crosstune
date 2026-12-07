import { RELOAD, UPDATE_BODY, UPDATE_TITLE } from '../features/account/keptDataCopy'
import { Button } from '../ui/Button'
import { Mark } from '../ui/Mark'

/**
 * The screen shown in place of the app when the local database came from a newer version. The
 * page reloads to pick up the newer build. `reload` is injectable so a test needs no page load.
 */
export function UpdateRequired({ reload = () => location.reload() }: { reload?: () => void }) {
  return (
    <main className="flex min-h-dvh items-center justify-center p-4">
      <div className="max-w-auth flex w-full flex-col items-center gap-4 text-center">
        <Mark className="h-18" />
        <h1 className="t-page-title m-0">{UPDATE_TITLE}</h1>
        <p className="t-body text-secondary m-0">{UPDATE_BODY}</p>
        <Button label={RELOAD} variant="primary" onPress={() => reload()} />
      </div>
    </main>
  )
}
