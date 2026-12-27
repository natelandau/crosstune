import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/workbooks.json'
import { openWorkbook } from './openWorkbook'
import { ImportReadError } from '../importReadError'
import type { Workbook } from './workbook'

const FOLDER = join(import.meta.dirname, '../../../../../fixtures/import/workbooks')

type WorkbookCase = { name: string; file: string; expected: Workbook | { error: string } }

async function readFixture(file: string): Promise<Workbook | { error: string }> {
  try {
    return await openWorkbook(new Uint8Array(readFileSync(join(FOLDER, file))))
  } catch (error) {
    if (error instanceof ImportReadError) return { error: error.reason }
    throw error
  }
}

describe('openWorkbook', () => {
  // The Swift client reads the same files, so both clients read every workbook the same way.
  test.each(cases as WorkbookCase[])('$name', async ({ file, expected }) => {
    expect(await readFixture(file)).toEqual(expected)
  })
})
