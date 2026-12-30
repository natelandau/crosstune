import { useFrame } from '../../../platform/frame'
import { Group } from '../../../ui/form/Group'
import { TextField } from '../../../ui/form/TextField'
import {
  HELP_WITH_PASTING,
  PASTE_HELP_URL,
  PASTE_INTRO,
  PASTE_LABEL,
  PASTE_NOTE,
  PASTE_PLACEHOLDER,
  PASTE_PLACEHOLDER_LARGE,
  PASTE_STEPS,
  PASTE_TIP,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { SourceLayout } from './SourceLayout'

const HELP = { label: HELP_WITH_PASTING, href: PASTE_HELP_URL }

/** Takes a list, spreadsheet cells, or links as text. */
export function PastePage({ text, onChange }: { text: string; onChange: (text: string) => void }) {
  const isPhone = useFrame() === 'phone'
  const field = (
    <Group header={isPhone ? undefined : PASTE_LABEL} footer={isPhone ? PASTE_NOTE : undefined}>
      <TextField
        standalone
        multiline
        rows={isPhone ? 10 : 14}
        label={PASTE_LABEL}
        placeholder={isPhone ? PASTE_PLACEHOLDER : PASTE_PLACEHOLDER_LARGE}
        value={text}
        onChange={onChange}
        autoFocus
      />
    </Group>
  )
  if (isPhone) {
    return (
      <>
        {field}
        <ImportHelp {...HELP} />
      </>
    )
  }
  return (
    <SourceLayout intro={PASTE_INTRO} steps={PASTE_STEPS} tip={PASTE_TIP} help={HELP}>
      {field}
    </SourceLayout>
  )
}
