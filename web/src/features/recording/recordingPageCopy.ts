/** The recording page's tabs at compact widths. */
export const DETAILS = 'Details'
export const LISTEN = 'Listen'

/** The recording page's row for the tune it is filed under. */
export const LINKED_TUNE_LABEL = 'Linked Tune'

/** The Tune editor's way to unfile the recording. */
export const REMOVE_FROM_TUNE = 'Remove from Tune'

/** The dashed buttons that stand in for a recording's missing tune and place on Details. */
export const LINK_TO_TUNE = 'Link to Tune…'
export const ADD_LOCATION = 'Add Location…'

/** The Source row and its editor's first field. */
export const SOURCE_LABEL = 'Source'
/** The Source editor's field for the web address the Source row opens. */
export const LINK_LABEL = 'Link'
export const SOURCE_HELP = 'The link is optional. With one, the Source row on the page opens it.'
/** The accessible name of the Source row's button that opens its link. */
export const openSourceLabel = (source: string) => `Open ${source}`
