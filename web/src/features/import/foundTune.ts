import type { PagePosition } from '../../api/types'
import type { Instrument, Mode, TimeSignature, TuneStatus } from '../../api/vocabulary'

export interface FoundLink {
  url: string
  title: string | null
}

/** One tune that an import source gave, before the musician checks it. */
export interface FoundTune {
  /** Empty when the source gave a link and no title. */
  title: string
  /** True once the source or a link gave it a title, also after the person cleared that title. */
  hadTitle: boolean
  alternateTitles: string[]
  key: string | null
  modes: Mode[]
  tunings: Partial<Record<Instrument, string>>
  /** Only a source that names its instruments, such as an export of Crosstune, gives these. */
  capos: Partial<Record<Instrument, number>>
  /** A tuning that the source wrote without saying which instrument it is for. */
  looseTuning: string | null
  status: TuneStatus | null
  genre: string | null
  tuneType: string | null
  timeSignature: TimeSignature | null
  partStructure: string | null
  composerNames: string[]
  learnedFromNames: string[]
  learnedOn: string | null
  notes: string | null
  performer: string | null
  links: FoundLink[]
  hardToRead: boolean
  /** The id of the photo page the tune is on, and where on it. */
  page: number | null
  position: PagePosition | null
  /** The text the tune was read from, as it was written. */
  source: string
  /** Values that were written but could not be used. */
  notImported: string[]
}

/** Make a found tune from the fields its source gave, with every other field empty. */
export function foundTune(title: string, fields: Partial<FoundTune> = {}): FoundTune {
  return {
    alternateTitles: [],
    key: null,
    modes: [],
    tunings: {},
    capos: {},
    looseTuning: null,
    status: null,
    genre: null,
    tuneType: null,
    timeSignature: null,
    partStructure: null,
    composerNames: [],
    learnedFromNames: [],
    learnedOn: null,
    notes: null,
    performer: null,
    links: [],
    hardToRead: false,
    page: null,
    position: null,
    source: '',
    notImported: [],
    hadTitle: title !== '',
    ...fields,
    title,
  }
}
