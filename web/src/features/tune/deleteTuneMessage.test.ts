import { describe, expect, it } from 'vitest'
import type { LocalFileState } from '../../db/recordings'
import { DELETE } from '../../ui/confirmCopy'
import { deleteTunesCopy } from './deleteTuneMessage'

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
    'names the count of recordings in every line the option changes: %i tunes',
    (tunes) => {
      const copy = deleteTunesCopy(tunes, views('uploaded', 'downloaded', 'uploaded'))
      expect(copy.message).toContain('3')
      expect(copy.option?.label).toContain('3')
      expect(copy.option?.selectedAction).toContain('3')
      expect(copy.option?.selectedMessage).toContain('3')
      expect(copy.option?.selectedAction).not.toBe(copy.action)
      expect(copy.option?.selectedMessage).not.toBe(copy.message)
    },
  )

  it('words one recording apart from several', () => {
    const one = deleteTunesCopy(1, views('uploaded'))
    const two = deleteTunesCopy(1, views('uploaded', 'uploaded'))
    expect(one.message).not.toBe(two.message.replace('2', '1'))
    expect(one.option?.label).not.toBe(two.option?.label.replace('2', '1'))
    expect(one.option?.selectedAction).not.toBe(two.option?.selectedAction.replace('2', '1'))
  })

  it('words one tune apart from several', () => {
    const one = deleteTunesCopy(1, views('uploaded'))
    const several = deleteTunesCopy(3, views('uploaded'))
    expect(one.message).not.toBe(several.message)
    expect(one.action).not.toBe(several.action)
    expect(one.option?.label).not.toBe(several.option?.label)
    expect(several.action).toContain('3')
  })

  it.each([
    { states: views('uploaded', 'downloaded'), warns: false },
    { states: views('uploaded', 'failed_upload'), warns: true },
  ])(
    'adds the not-uploaded warning only to the checked message: warns $warns',
    ({ states, warns }) => {
      const copy = deleteTunesCopy(1, states)
      const uploaded = deleteTunesCopy(1, views('uploaded', 'uploaded'))
      expect(copy.message).toBe(uploaded.message)
      expect(copy.option?.selectedMessage === uploaded.option?.selectedMessage).toBe(!warns)
    },
  )
})
