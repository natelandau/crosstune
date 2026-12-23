import type { ReactNode } from 'react'
import { SPLASH_LABEL } from '../auth/links'
import { Mark } from '../ui/Mark'
import { LoadingStrings } from './LoadingStrings'
import { useSplashShown } from './useSplashHold'

/**
 * The one loading screen the app allows: everywhere else loading is silence. The mark and the
 * strings keep one place whatever `children` adds below them, so nothing moves as words arrive.
 * `playing` is false once the wait has failed.
 */
export function Splash({ playing = true, children }: { playing?: boolean; children?: ReactNode }) {
  useSplashShown(playing)
  return (
    <main className="flex min-h-dvh flex-col items-center gap-6 px-6 pt-[max(1.5rem,calc(50dvh-4.5rem))] pb-6 text-center">
      <Mark className="h-10" />
      {playing ? (
        <div role="status" aria-label={SPLASH_LABEL} className="flex flex-col items-center gap-6">
          <LoadingStrings playing />
          <div className="t-body text-secondary">{children}</div>
        </div>
      ) : (
        <>
          <LoadingStrings playing={false} />
          {children}
        </>
      )}
    </main>
  )
}
