import { Fragment, useRef } from 'react'
import type { Key, Selection } from 'react-aria-components'
import { Link, useMatch, useNavigate, useParams } from 'react-router'
import { SETTINGS_STATS_PATH, settingsPagePath } from './settingsPaths'
import { storedAudioQuality } from '../../db/recordings'
import { storedTunerA4Hz } from '../../db/types'
import { useAppearance } from '../../theme/appearance'
import { syncedLine } from './lastSynced'
import { aboutLine, ACKNOWLEDGEMENTS, SETTINGS_CATEGORIES } from './settingsCopy'
import { useAccountSettings } from './useAccountSettings'
import { useInstrumentsSetting } from './useInstrumentsSetting'
import { useSettingsRow } from './useSettingsRow'
import { useStatsSummary } from './useStatsSummary'
import { useSyncSettings } from './useSyncSettings'
import { InstallGroup } from './InstallGroup'
import { RowSummary } from './RowSummary'
import { BLOCK } from './settingsBlock'
import { useInstallOffer } from '../../platform/installOffer'
import { useFocusFallback } from '../../ui/useFocusFallback'
import { SUMMARY_SEPARATOR } from '../stats/copy'
import { APP_VERSION } from '../../version'
import { useLeaveTo } from '../../layout/backHistory'
import { destination, lastTab, lastTabRoot } from '../../layout/destinations'
import { useFrame } from '../../platform/frame'
import { ColumnTitle } from '../../layout/ColumnTitle'
import { BackLink, PaneBar } from '../../layout/PaneBar'
import { SYNC_ATTENTION } from '../../layout/syncAttention'
import { OutsideLink } from '../../ui/OutsideLink'
import { Row } from '../../ui/Row'
import { RowList } from '../../ui/RowList'
import { StatusSplitBar } from '../../ui/StatusSplitBar'
import { useNow } from '../../ui/useNow'
import { isPlainClick } from '../../ui/isPlainClick'
import { isSettingsPage, SETTINGS_PAGES, type SettingsValues } from './settingsPages'

const SETTINGS = destination('settings')
/** The file that the build writes, which the service worker leaves to the network. */
const LICENSES_PATH = '/licenses.txt'
const CATEGORIES = SETTINGS_PAGES.filter((page) => page.id !== 'account')

/**
 * The Settings root: the account and the catalog as blocks, then a row for each category, and
 * the version below. Each opens its page, pushed on phone and split and in the detail on wide.
 */
export function SettingsRoot() {
  const { page, placeId } = useParams()
  // A saved location is open on its own address, under the Recordings page's.
  const onLocation = placeId !== undefined
  const open = isSettingsPage(page) ? page : onLocation ? 'recordings' : undefined
  const frame = useFrame()
  const wide = frame === 'wide'
  const navigate = useNavigate()
  const values = useSettingsValues()
  const offer = useInstallOffer()
  const titleRef = useRef<HTMLHeadingElement>(null)
  useFocusFallback(titleRef, {
    controls: { webInstall: offer.webInstall, appStore: offer.appStore !== 'none' },
    trigger: false,
    sheetOpen: false,
  })
  const statsOpen = useMatch(`${SETTINGS_STATS_PATH}/*`) !== null
  const statsTune = useMatch(`${SETTINGS_STATS_PATH}/tunes/:tuneId`) !== null
  // On wide one page replaces the one before, so walking the rows with the arrows leaves no
  // entry in history for every page passed.
  const replace = wide && (open !== undefined || statsOpen)
  const choose = (key: Key) => {
    const id = String(key)
    // Choosing the page again from one of its locations returns to its list.
    if (!isSettingsPage(id) || (id === open && !onLocation)) return
    void navigate(settingsPagePath(id), { replace })
  }

  return (
    <>
      <PaneBar
        title={SETTINGS.label}
        leading={
          // The phone opens Settings from a tab's account button, so Back returns to that tab.
          frame === 'phone' ? (
            <BackLink to={lastTabRoot()} label={destination(lastTab()).label} />
          ) : undefined
        }
      />
      <ColumnTitle title={SETTINGS.label} titleRef={titleRef} />
      <div className="flex flex-col gap-4 px-4 pb-4">
        <AccountBlock current={open === 'account'} replace={replace} />
        <StatsBlock current={statsOpen} replace={wide && open !== undefined} fromTune={statsTune} />
      </div>
      <RowList
        label={SETTINGS_CATEGORIES}
        {...(wide && open
          ? {
              // Selection follows focus only once a page is open, so tabbing into the list
              // never opens one; until then a row opens its page as its action, as `RowList`
              // says.
              selectionMode: 'single',
              selectionBehavior: 'replace',
              disallowEmptySelection: true,
              // Empty on a location, so choosing its page again is a change of selection.
              selectedKeys: new Set(onLocation ? [] : [open]),
              onSelectionChange: (keys: Selection) => {
                if (keys === 'all') return
                const [key] = keys
                if (key !== undefined) choose(key)
              },
            }
          : { onAction: choose })}
      >
        {CATEGORIES.map((category) => {
          const summary = category.summary?.(values)
          const Icon = category.icon
          return (
            <Row
              key={category.id}
              id={category.id}
              textValue={summary ? `${category.title}, ${summary}` : category.title}
              leading={<Icon className="text-secondary size-5 shrink-0" aria-hidden />}
              title={category.title}
              current={onLocation && wide && category.id === open}
              trailing={summary ? <RowSummary>{summary}</RowSummary> : undefined}
            />
          )
        })}
      </RowList>
      <InstallGroup offer={offer} />
      <p className="t-secondary text-secondary px-4 pt-6">{aboutLine(APP_VERSION)}</p>
      <p className="t-secondary px-4 pt-2 pb-8">
        <OutsideLink href={LICENSES_PATH}>{ACKNOWLEDGEMENTS}</OutsideLink>
      </p>
    </>
  )
}

function useSettingsValues(): SettingsValues {
  const instruments = useInstrumentsSetting()
  const row = useSettingsRow()
  const quality = storedAudioQuality(row)
  const appearance = useAppearance()
  return {
    instruments: instruments.instruments ? instruments.summary : '',
    quality,
    appearance,
    tunerA4Hz: storedTunerA4Hz(row),
  }
}

/** Who is signed in, with the sync state as its second line in the sync badge's color. */
function AccountBlock({ current, replace }: { current: boolean; replace: boolean }) {
  const { identity, label } = useAccountSettings()
  const { status, statusLabel, lastSynced } = useSyncSettings()
  const now = useNow()
  const tone = SYNC_ATTENTION[status]
  return (
    <Link
      to={settingsPagePath('account')}
      replace={replace}
      aria-current={current ? 'page' : undefined}
      className={`${BLOCK} aria-[current=page]:bg-tint`}
    >
      <span className="t-body block truncate">{identity?.name ?? label}</span>
      <span className={`t-secondary block truncate ${tone ?? 'text-secondary'}`}>
        {tone ? statusLabel : syncedLine(lastSynced, now)}
      </span>
    </Link>
  )
}

/**
 * The catalog in one line over a bar split by status, opening the stats page. While a tune
 * opened from the stats shows, it leaves the tune for the stats, as Back would.
 */
function StatsBlock({
  current,
  replace,
  fromTune,
}: {
  current: boolean
  replace: boolean
  fromTune: boolean
}) {
  const summary = useStatsSummary()
  const leave = useLeaveTo()
  // Until the rows are read, an empty block holds the place so the rows below never shift.
  if (!summary)
    return (
      <div aria-hidden className={BLOCK}>
        <span className="t-body block"> </span>
      </div>
    )
  const { parts, byStatus } = summary
  return (
    <Link
      to={SETTINGS_STATS_PATH}
      // Unset, a link to the address already shown replaces it rather than stacking a copy.
      replace={replace || undefined}
      aria-current={current ? 'page' : undefined}
      className={`${BLOCK} aria-[current=page]:bg-tint`}
      onClick={(event) => {
        if (!fromTune || !isPlainClick(event)) return
        event.preventDefault()
        leave(SETTINGS_STATS_PATH)
      }}
    >
      <span className="t-body t-num block">
        {/* The line breaks only between parts, never inside a count such as "9 h 12 min". */}
        {parts.map((part, index) => (
          <Fragment key={index}>
            {index > 0 && SUMMARY_SEPARATOR}
            <span className="whitespace-nowrap">{part}</span>
          </Fragment>
        ))}
      </span>
      <StatusSplitBar byStatus={byStatus} named className="mt-2 h-1.5" />
    </Link>
  )
}
