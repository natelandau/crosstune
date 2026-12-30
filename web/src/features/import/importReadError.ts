/** What a source that cannot be read is: an Excel file, or any text, pasted or from a file. */
export type ReadSource = 'workbook' | 'text'

export type ReadFailure = 'password_protected' | 'not_a_workbook' | 'not_a_text' | 'too_large'

/** A source that cannot be read. It never carries the source's name or content. */
export class ImportReadError extends Error {
  readonly source: ReadSource
  readonly reason: ReadFailure

  constructor(source: ReadSource, reason: ReadFailure) {
    super(`Expected a ${source} that can be read, got one that is ${reason}`)
    this.name = 'ImportReadError'
    this.source = source
    this.reason = reason
  }
}

/** A file that was read and holds no tunes. Its message is for the person. */
export class NoTunesError extends Error {
  constructor(message: string) {
    super(message)
    this.name = 'NoTunesError'
  }
}
