import { useRef } from 'react'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import {
  CHOOSE_FILE_BUTTON,
  DROP_A_FILE,
  FILE_INTRO,
  FILE_KINDS,
  FILE_STEPS,
  FILE_TIP,
  FILES_HELP_URL,
  HELP_WITH_FILES,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { IMPORT_FILE_TYPES } from '../openImportFile'
import { SourceLayout } from './SourceLayout'

const HELP = { label: HELP_WITH_FILES, href: FILES_HELP_URL }

/** Takes one spreadsheet, CSV, or text file. */
export function FilePage({
  fileRead,
  onFiles,
}: {
  /** The read of the chosen file, which the button shows. */
  fileRead: Promise<void> | null
  onFiles: (files: File[]) => void
}) {
  const isPhone = useFrame() === 'phone'
  const picker = useRef<HTMLInputElement>(null)
  const choose = (
    <>
      <Button
        variant="secondary"
        label={CHOOSE_FILE_BUTTON}
        work={fileRead}
        showDone={false}
        onPress={() => picker.current?.click()}
      />
      {/* The native picker cannot be styled, so it hides behind the button, out of the tab
          order and the tree, which the button already names. */}
      <input
        ref={picker}
        type="file"
        accept={IMPORT_FILE_TYPES}
        hidden
        aria-hidden
        tabIndex={-1}
        onChange={(event) => {
          const files = [...(event.target.files ?? [])]
          event.target.value = ''
          onFiles(files)
        }}
      />
    </>
  )
  if (isPhone) {
    return (
      <>
        <div className="px-4 pt-4">
          {choose}
          <p className="t-secondary text-secondary pt-2">{FILE_KINDS}</p>
        </div>
        <ImportHelp {...HELP} />
      </>
    )
  }
  return (
    <SourceLayout intro={FILE_INTRO} steps={FILE_STEPS} tip={FILE_TIP} help={HELP}>
      <div className="border-strong mt-4 flex flex-col items-center gap-3 rounded-(--radius) border-[1.5px] border-dashed px-4 py-12 text-center">
        <p className="t-body font-semibold">{DROP_A_FILE}</p>
        <p className="t-secondary text-secondary">{FILE_KINDS}</p>
        {choose}
      </div>
    </SourceLayout>
  )
}
