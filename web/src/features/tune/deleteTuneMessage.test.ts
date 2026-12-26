import { describe, expect, it } from 'vitest'
import type { LocalFileState } from '../../db/recordings'
import { DELETE } from '../../ui/confirmCopy'
import { deleteTunesCopy, RECORDINGS_NOT_UPLOADED } from './deleteTuneMessage'

function views(...states: (LocalFileState | null)[]) {
  return states.map((state) => ({ file: state ? { local_state: state } : undefined }))
}

describe('deleteTunesCopy', () => {
  it.each([1, 3])('offers no option and a bare Delete with no recordings: %i tunes', (tunes) => {
    const copy = deleteTunesCopy(tunes, [])
    expect(copy.option).toBeUndefined()
    expect(copy.action).toBe(DELETE)
  })

  it.each([1, 3])(
    'names the count of recordings in the message and the option: %i tunes',
    (tunes) => {
      const copy = deleteTunesCopy(tunes, views('uploaded', 'downloaded', 'uploaded'))
      expect(copy.message).toContain('3')
      expect(copy.option?.action).toContain('3')
      expect(copy.option?.action).not.toBe(copy.action)
    },
  )

  it('words one recording apart from several', () => {
    const one = deleteTunesCopy(1, views('uploaded'))
    const two = deleteTunesCopy(1, views('uploaded', 'uploaded'))
    expect(one.message).not.toBe(two.message.replace('2', '1'))
    expect(one.option?.action).not.toBe(two.option?.action.replace('2', '1'))
  })

  it('words one tune apart from several', () => {
    const one = deleteTunesCopy(1, views('uploaded'))
    const several = deleteTunesCopy(3, views('uploaded'))
    expect(one.message).not.toBe(several.message)
    expect(one.action).not.toBe(several.action)
    expect(one.option?.action).not.toBe(several.option?.action)
    expect(several.action).toContain('3')
  })

  it.each([
    { states: views('uploaded', 'downloaded'), warns: false },
    { states: views('uploaded', 'failed_upload'), warns: true },
  ])('warns of recordings not uploaded only when one is not: warns $warns', ({ states, warns }) => {
    expect(deleteTunesCopy(1, states).message.includes(RECORDINGS_NOT_UPLOADED)).toBe(warns)
  })
})
