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

export type WorkbookErrorReason = 'password_protected' | 'not_a_workbook' | 'too_large'

/** A file that cannot be read as a workbook. It never carries the file's name or content. */
export class WorkbookError extends Error {
  readonly reason: WorkbookErrorReason

  constructor(reason: WorkbookErrorReason) {
    super(`Expected an Excel workbook that can be read, got one that is ${reason}`)
    this.name = 'WorkbookError'
    this.reason = reason
  }
}
