import { describe, expect, it } from 'vitest'
import { playerNames } from './players'

describe('playerNames', () => {
  it.each([
    ['Ruth Adams, Ben and Ada', ['Ruth Adams', 'Ben', 'Ada']],
    ['Anderson & Brandy', ['Anderson', 'Brandy']],
    ['Ruth, , & Ben', ['Ruth', 'Ben']],
    ['Ada / Ben + Cy; Dee\nEve', ['Ada', 'Ben', 'Cy', 'Dee', 'Eve']],
    ['Ada AND Ben\r\nCy', ['Ada', 'Ben', 'Cy']],
    ['Ada & & Ben', ['Ada', 'Ben']],
    ['Ada/Ben', ['Ada/Ben']],
    ['   ', []],
  ])('reads %j as %j', (text, names) => {
    expect(playerNames(text)).toEqual(names)
  })
})
