/** The code that reads a kind of file could not be loaded, such as with no connection. */
export class ReaderLoadError extends Error {
  constructor(cause: unknown) {
    super('Expected the code that reads this file to load, got a failed import', { cause })
    this.name = 'ReaderLoadError'
  }
}

/**
 * Load a reader on demand, and tell a failed load apart from a file that cannot be read.
 *
 * @throws ReaderLoadError when the browser cannot fetch the reader's code.
 */
export async function loadReader<Reader>(load: () => Promise<Reader>): Promise<Reader> {
  try {
    return await load()
  } catch (error) {
    // Every browser rejects an import that it cannot fetch with a TypeError.
    if (error instanceof TypeError) throw new ReaderLoadError(error)
    throw error
  }
}
