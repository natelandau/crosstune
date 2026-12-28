import { Table } from 'lucide-react'
import { useLayoutEffect, useRef } from 'react'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import { FeatureIcon } from '../../../ui/FeatureIcon'
import { restoreFocusIfLost } from '../../../ui/paneFocus'
import { unavailableNow } from '../../links/findRecordingsCopy'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import {
  CHOOSE_FROM_GOOGLE,
  CONTINUE_WITH_GOOGLE,
  GOOGLE_SHEETS,
  GOOGLE_SHEETS_ACCESS,
  GOOGLE_SHEETS_INTRO,
  GOOGLE_SHEETS_READ_ONLY,
  GOOGLE_SHEETS_SIGN_IN,
  GOOGLE_SHEETS_STEPS,
  GOOGLE_SHEETS_TIP,
  HELP_WITH_GOOGLE_SHEETS,
  IMPORT_OFFLINE,
  SHEETS_HELP_URL,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { ImportNote } from '../ImportNote'
import { SourceLayout } from '../sources/SourceLayout'
import type { SheetsSession } from '../useImport'

const HELP = { label: HELP_WITH_GOOGLE_SHEETS, href: SHEETS_HELP_URL }

/** Opens Google's sign-in window. A phone has it at the foot of the import. */
export function ContinueWithGoogle({ sheets }: { sheets: SheetsSession }) {
  const isPhone = useFrame() === 'phone'
  return (
    <Button
      variant="outline"
      fullWidth={isPhone}
      label={CONTINUE_WITH_GOOGLE}
      glyph={<img src="/google-logo.svg" alt="" className="size-5 shrink-0" />}
      isDisabled={!sheets.canChoose}
      work={sheets.read}
      showDone={false}
      onPress={sheets.choose}
    />
  )
}

function ProblemNote({ sheets }: { sheets: SheetsSession }) {
  const { problem, load } = sheets
  const content = useRef<HTMLDivElement>(null)
  // Try Again leaves the page as it is pressed, with the focus on it.
  useLayoutEffect(() => {
    restoreFocusIfLost(() =>
      content.current?.closest<HTMLElement>('[data-pane-focus]')?.focus({ preventScroll: true }),
    )
  }, [problem])
  return (
    <div ref={content}>
      {problem === 'offline' ? (
        <ImportNote text={IMPORT_OFFLINE} />
      ) : (
        <ImportNote text={problem && unavailableNow(GOOGLE_SHEETS)}>
          <Button variant="secondary" label={TRY_AGAIN} onPress={load} />
        </ImportNote>
      )}
    </div>
  )
}

/** Takes a sheet of the person's Google account, which they choose in Google's own windows. */
export function SheetsPage({ sheets }: { sheets: SheetsSession }) {
  const isPhone = useFrame() === 'phone'
  if (isPhone) {
    return (
      <>
        <div className="flex flex-col items-center gap-3 px-4 pt-6 text-center">
          <FeatureIcon icon={Table} size="large" />
          <h3 className="t-heading">{CHOOSE_FROM_GOOGLE}</h3>
          <p className="t-body">{GOOGLE_SHEETS_SIGN_IN}</p>
          <p className="t-secondary text-secondary">{GOOGLE_SHEETS_READ_ONLY}</p>
          <ImportHelp {...HELP} />
        </div>
        <ProblemNote sheets={sheets} />
      </>
    )
  }
  return (
    <SourceLayout
      intro={GOOGLE_SHEETS_INTRO}
      steps={GOOGLE_SHEETS_STEPS}
      tip={GOOGLE_SHEETS_TIP}
      help={HELP}
    >
      <div className="flex flex-col items-center gap-3 px-4 py-12 text-center">
        <FeatureIcon icon={Table} size="large" />
        <p className="t-body">
          {GOOGLE_SHEETS_ACCESS} {GOOGLE_SHEETS_READ_ONLY}
        </p>
        <ContinueWithGoogle sheets={sheets} />
      </div>
      <ProblemNote sheets={sheets} />
    </SourceLayout>
  )
}
