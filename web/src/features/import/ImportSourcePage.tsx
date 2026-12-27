import {
  Camera,
  CircleAlert,
  ClipboardList,
  FileText,
  Image,
  Link,
  Table,
  type LucideIcon,
} from 'lucide-react'
import { useFrame } from '../../platform/frame'
import { useOnline } from '../../sync/SyncProvider'
import { FeatureIcon } from '../../ui/FeatureIcon'
import { Group } from '../../ui/form/Group'
import { PressableRow } from '../../ui/PressableRow'
import { ImportHelp } from './ImportHelp'
import {
  CHOOSE_FILE,
  CHOOSE_PHOTOS,
  CHOOSE_PHOTOS_DETAIL,
  DROP_NOTE,
  FILE,
  FILE_DETAIL,
  GOOGLE_SHEETS,
  GOOGLE_SHEETS_DETAIL,
  HELP_WITH_IMPORTING,
  IMPORT_HELP_URL,
  IMPORT_OFFLINE,
  PASTE,
  PASTE_DETAIL,
  PASTE_DETAIL_LARGE,
  PHOTOS,
  PHOTOS_DETAIL,
  PLAYLIST_LINK,
  PLAYLIST_LINK_DETAIL,
  PLAYLIST_LINK_DETAIL_LARGE,
  SOURCE_INTRO,
  TAKE_PHOTO,
  TAKE_PHOTO_DETAIL,
} from './importCopy'
import type { SourcePageName } from './importPages'

interface SourceChoice {
  page: SourcePageName
  icon: LucideIcon
  title: string
  detail: string
}

/** The sources in their groups, as a phone shows them. */
const PHONE_GROUPS: readonly (readonly SourceChoice[])[] = [
  [
    { page: 'photos', icon: Camera, title: TAKE_PHOTO, detail: TAKE_PHOTO_DETAIL },
    { page: 'photos', icon: Image, title: CHOOSE_PHOTOS, detail: CHOOSE_PHOTOS_DETAIL },
  ],
  [{ page: 'sheets', icon: Table, title: GOOGLE_SHEETS, detail: GOOGLE_SHEETS_DETAIL }],
  [
    { page: 'paste', icon: ClipboardList, title: PASTE, detail: PASTE_DETAIL },
    { page: 'link', icon: Link, title: PLAYLIST_LINK, detail: PLAYLIST_LINK_DETAIL },
    { page: 'file', icon: FileText, title: CHOOSE_FILE, detail: FILE_DETAIL },
  ],
]

const LARGE_GROUPS: readonly (readonly SourceChoice[])[] = [
  [
    { page: 'photos', icon: Image, title: PHOTOS, detail: PHOTOS_DETAIL },
    { page: 'sheets', icon: Table, title: GOOGLE_SHEETS, detail: GOOGLE_SHEETS_DETAIL },
    { page: 'paste', icon: ClipboardList, title: PASTE, detail: PASTE_DETAIL_LARGE },
    { page: 'link', icon: Link, title: PLAYLIST_LINK, detail: PLAYLIST_LINK_DETAIL_LARGE },
    { page: 'file', icon: FileText, title: FILE, detail: FILE_DETAIL },
  ],
]

const NEEDS_CONNECTION: ReadonlySet<SourcePageName> = new Set(['photos', 'sheets', 'link'])

/** The first page of an import: every place that the person can bring tunes from. */
export function ImportSourcePage({ onChoose }: { onChoose: (page: SourcePageName) => void }) {
  const isPhone = useFrame() === 'phone'
  const online = useOnline()
  return (
    <>
      <p className="t-body px-4">{SOURCE_INTRO}</p>
      {/* Always mounted, so a screen reader hears the note when the connection drops. */}
      <div role="status">
        {!online && (
          <div className="bg-tint mt-4 flex items-start gap-3 rounded-(--radius) px-4 py-3">
            <CircleAlert className="text-accent size-5 shrink-0" aria-hidden />
            <p className="t-secondary min-w-0 flex-1">{IMPORT_OFFLINE}</p>
          </div>
        )}
      </div>
      {(isPhone ? PHONE_GROUPS : LARGE_GROUPS).map((choices) => (
        <Group key={choices[0]?.title}>
          {choices.map(({ page, icon, title, detail }) => (
            <PressableRow
              key={title}
              chevron
              isDisabled={!online && NEEDS_CONNECTION.has(page)}
              onPress={() => onChoose(page)}
              className="py-2.5 data-[disabled]:opacity-40"
            >
              <FeatureIcon icon={icon} size="large" />
              <span className="min-w-0 flex-1">
                <span className="block">{title}</span>{' '}
                <span className="t-secondary text-secondary block whitespace-pre-line">
                  {detail}
                </span>
              </span>
            </PressableRow>
          ))}
        </Group>
      ))}
      {!isPhone && <p className="t-secondary text-secondary px-4 pt-4">{DROP_NOTE}</p>}
      <ImportHelp label={HELP_WITH_IMPORTING} href={IMPORT_HELP_URL} />
    </>
  )
}
