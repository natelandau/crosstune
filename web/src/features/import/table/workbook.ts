export interface WorkbookTab {
  name: string
  rows: string[][]
}

export interface Workbook {
  /** The visible tabs of cells, in order. */
  tabs: WorkbookTab[]
  /** True when the workbook counts days from 1904, not from 1900. */
  date1904: boolean
}
