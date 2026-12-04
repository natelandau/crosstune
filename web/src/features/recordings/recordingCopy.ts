/** Recording labels the end-to-end suite needs, kept free of app imports so Node can load them. */

export const RECORDING_NAME_LABEL = 'Recording name'

/** The action that opens an imported recording on the site it came from. */
export const openOn = (label: string) => `Open on ${label}`

/** The exact time a recording was made, shown while its date is being edited. */
export const recordedAtNote = (time: string) => `Recorded at ${time}`

/** The meta line of a recording the server refused for the free plan, which waits on this device. */
export const WAITS_FOR_ROOM = 'On this device only. Syncs when there is room or you subscribe.'

/** The meta line of a recording the free plan holds back, which does not play. */
export const OVER_FREE_LIMIT = 'Over the free limit'
