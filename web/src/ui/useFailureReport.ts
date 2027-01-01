import { useCallback, useEffect, useRef } from 'react'
import { useFailureAlert } from './Confirm'
import { useScopeShown } from './ShownScope'
import { SOMETHING_WENT_WRONG } from './useAction'
import { useLatest } from './useLatest'

/** What a failure says, in words written for the musician. */
export interface Failure {
  message: string
  /** What the alert says instead, for a message that is clear only on its own screen. */
  alertMessage?: string
  /** The alert's title, for a result that is not a plain failure. */
  alertTitle?: string
}

/** Shows a failure. Resolves once the musician closes its alert, or at once when inline. */
export type ReportFailure = (failure: Failure) => Promise<void>

/**
 * Returns a function that shows a failure where the musician can read it, whenever it lands:
 * through `showInline` while the calling screen is on screen, and in an alert once the screen
 * has gone or another page covers it. Call it from the screen that draws the error line, not
 * from a sheet over it, and leave `showInline` out when no screen has a line for the failure.
 */
export function useFailureReport(showInline?: (message: string) => void): ReportFailure {
  const alert = useFailureAlert()
  const inlineRef = useLatest(showInline)
  const shown = useScopeShown()
  const onScreen = useRef(shown)
  useEffect(() => {
    onScreen.current = shown
    return () => {
      onScreen.current = false
    }
  }, [shown])
  return useCallback(
    async ({ message, alertMessage = message, alertTitle = SOMETHING_WENT_WRONG }) => {
      if (onScreen.current && inlineRef.current) inlineRef.current(message)
      else await alert({ title: alertTitle, message: alertMessage })
    },
    [alert, inlineRef],
  )
}
