import { ArrowUpRight } from 'lucide-react'
import { useState } from 'react'
import { useAuthSession } from '../../../auth/AuthContext'
import { setAllAIAllowed } from '../../../commands/settings'
import { useDb } from '../../../db/DbProvider'
import { isAIAllowed } from '../../../db/types'
import { EXPORT_DATA } from '../export/exportCopy'
import {
  EXPORT_HEADER,
  EXPORT_HELP,
  IMPORT_HEADER,
  IMPORT_HELP,
  MORE_INFO,
  READ_LISTS_WITH_AI,
  READ_LISTS_WITH_AI_HELP,
} from '../settingsCopy'
import { useSettingsRow } from '../useSettingsRow'
import { ButtonRow } from '../../../ui/form/ButtonRow'
import { Group } from '../../../ui/form/Group'
import { Switch } from '../../../ui/form/Switch'
import { useAction } from '../../../ui/useAction'
import { useAnalytics } from '../../../usage/AnalyticsProvider'
import { ImportSheet } from '../../import/ImportSheet'
import { IMPORT_HELP_URL, IMPORT_TUNES } from '../../import/importCopy'
import { aiAnswersFor } from '../../import/sources/aiAnswers'
import { ExportSheet } from './ExportSheet'

/** Bringing tunes in and taking them out, and whether AI may read what is brought in. */
export function ImportExportPage() {
  const [importing, setImporting] = useState(false)
  const [exporting, setExporting] = useState(false)
  return (
    <>
      <Group header={IMPORT_HEADER}>
        <ButtonRow
          description={
            <>
              {IMPORT_HELP}{' '}
              <a
                href={IMPORT_HELP_URL}
                target="_blank"
                rel="noopener noreferrer"
                className="text-primary inline-flex items-center gap-0.5"
              >
                {MORE_INFO}
                <ArrowUpRight className="size-3.5 shrink-0" aria-hidden />
              </a>
            </>
          }
          button={{ label: IMPORT_TUNES, onPress: () => setImporting(true) }}
        />
      </Group>
      <AIReadingGroup />
      <Group header={EXPORT_HEADER}>
        <ButtonRow
          description={EXPORT_HELP}
          button={{ label: EXPORT_DATA, onPress: () => setExporting(true) }}
        />
      </Group>
      <ImportSheet open={importing} entry="settings" onClosed={() => setImporting(false)} />
      <ExportSheet open={exporting} onClosed={() => setExporting(false)} />
    </>
  )
}

/** One switch for the answers that an import asks for photos and for text on their own. */
function AIReadingGroup() {
  const db = useDb()
  const { userId } = useAuthSession()
  const settings = useSettingsRow()
  const analytics = useAnalytics()
  const { attempt, error } = useAction()
  const change = (allowed: boolean) =>
    void attempt(
      async () => {
        await setAllAIAllowed(db, userId, allowed)
        aiAnswersFor(db).dropYeses()
      },
      () => analytics.send('setting_changed', { setting: 'read_lists_with_ai', value: allowed }),
    )
  return (
    <Group footer={READ_LISTS_WITH_AI_HELP} error={error ?? undefined}>
      <Switch
        label={READ_LISTS_WITH_AI}
        isSelected={isAIAllowed(settings, 'photos') || isAIAllowed(settings, 'text')}
        onChange={change}
      />
    </Group>
  )
}
