import { formatBytes, formatCount } from '../../../text/format'
export const EXPORT_DATA = 'Export Data'
export const EXPORT_TITLE = 'Export Data'
export const EXPORT_ACTION = 'Export'
export const exportNeedsConnection = (missing: number) =>
  `Connect to the internet to export ${formatCount(missing)} ${missing === 1 ? 'file that is' : 'files that are'} not on this device.`
export const EXPORT_COMPLETE_NOTE =
  'Exports your tunes, lists, and recording details as spreadsheets, with every recording and scan, in one zip file.'
export const exportProgress = (done: number, total: number) =>
  `Preparing file ${formatCount(done)} of ${formatCount(total)}`

export const exportNeedsSpace = (bytesShort: number | null) =>
  `Not enough free space on this device to export. Free up ${bytesShort === null ? 'some space' : `about ${formatBytes(bytesShort, { roundUp: true })}`} and try again.`
