import { expect, it, vi } from 'vitest'
import { readPages } from './readPages'

/** A sender whose answers arrive only when the test gives them. */
function heldSender() {
  const sent: string[] = []
  const answers = new Map<string, (outcome: string) => void>()
  const send = (page: string) => {
    sent.push(page)
    return new Promise<string>((resolve) => answers.set(page, resolve))
  }
  const answer = async (page: string, outcome: string) => {
    answers.get(page)?.(outcome)
    await new Promise((resolve) => setTimeout(resolve))
  }
  return { sent, send, answer }
}

it('readPages sends two at a time and retries one', async () => {
  const { sent, send, answer } = heldSender()
  const onPage = vi.fn()
  const onSettled = vi.fn()
  const reads = readPages(['1', '2', '3', '4'], send, onPage, onSettled)
  expect(sent).toEqual(['1', '2'])

  // The second answer can arrive first.
  await answer('2', 'read')
  expect(sent).toEqual(['1', '2', '3'])
  await answer('1', 'failed')
  await answer('3', 'read')
  expect(sent).toEqual(['1', '2', '3', '4'])
  expect(onSettled).not.toHaveBeenCalled()
  await answer('4', 'read')
  expect(onSettled).toHaveBeenCalledTimes(1)

  reads.retry('1')
  await answer('1', 'read')
  expect(sent).toEqual(['1', '2', '3', '4', '1'])
  expect(onPage.mock.calls).toEqual([
    ['2', 'read'],
    ['1', 'failed'],
    ['3', 'read'],
    ['4', 'read'],
    ['1', 'read'],
  ])
  expect(onSettled).toHaveBeenCalledTimes(2)
})
