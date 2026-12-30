import { Camera, ClipboardList, FileText, Image, Link, Table, type LucideIcon } from 'lucide-react'
import { useFrame } from '../../platform/frame'
import { useOnline } from '../../sync/SyncProvider'
import { FeatureIcon } from '../../ui/FeatureIcon'
import { Group } from '../../ui/form/Group'
import { PressableRow } from '../../ui/PressableRow'
import { googleSettings } from './google/googleSheets'
import { ImportHelp } from './ImportHelp'
import {
  CHOOSE_FILE,
  CHOOSE_PHOTOS,
  CHOOSE_PHOTOS_DETAIL,
  COMING_SOON,
  DROP_NOTE,
  FILE,
  FILE_DETAIL,
  GOOGLE_SHEETS,
  GOOGLE_SHEETS_DETAIL,
  HELP_WITH_IMPORTING,
  IMPORT_HELP_URL,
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
import { PhotosBlockNote } from './sources/PhotosBlockNote'
import type { PhotoSession } from './useImport'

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

const isComingSoon = (page: SourcePageName) => page === 'sheets' && googleSettings() === null

/** The first page of an import: every place that the person can bring tunes from. */
export function ImportSourcePage({
  photos,
  onGetPremium,
  onChoose,
}: {
  photos: Pick<PhotoSession, 'pages' | 'block' | 'allowance'>
  onGetPremium: () => void
  onChoose: (page: SourcePageName) => void
}) {
  const isPhone = useFrame() === 'phone'
  const online = useOnline()
  const isOff = (page: SourcePageName) => {
    // Photos that the import holds can have tunes that were read before.
    if (page === 'photos' && photos.pages.length > 0) return false
    if (isComingSoon(page)) return true
    return (!online && NEEDS_CONNECTION.has(page)) || (page === 'photos' && photos.block !== null)
  }
  return (
    <>
      <p className="t-body px-4">{SOURCE_INTRO}</p>
      <PhotosBlockNote photos={photos} isOffline={!online} onGetPremium={onGetPremium} />
      {(isPhone ? PHONE_GROUPS : LARGE_GROUPS).map((choices) => (
        <Group key={choices[0]?.title}>
          {choices.map(({ page, icon, title, detail }) => (
            <PressableRow
              key={title}
              chevron
              isDisabled={isOff(page)}
              onPress={() => onChoose(page)}
              className="py-2.5 data-[disabled]:opacity-40"
            >
              <FeatureIcon icon={icon} size="large" />
              <span className="min-w-0 flex-1">
                <span className="block">{title}</span>{' '}
                <span className="t-secondary text-secondary block whitespace-pre-line">
                  {isComingSoon(page) ? COMING_SOON : detail}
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
