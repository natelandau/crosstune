import { afterEach, describe, expect, it, vi } from 'vitest'
import type { LinksOutcome } from '../../../sync/types'
import { foundTune, type FoundTune } from '../foundTune'
import { LINKS_PER_REQUEST, linksToLookUp, resolveLinks, type LookUpLinks } from './resolveLinks'

const url = (n: number) => `https://youtu.be/${n}`
const linked = (title: string, ...urls: string[]) =>
  foundTune(title, { links: urls.map((link) => ({ url: link, title: null })) })
/** Tunes with no title and one link each. */
const bare = (count: number) => Array.from({ length: count }, (_, n) => linked('', url(n)))

const answer = (urls: string[], title: (link: string) => string | null): LinksOutcome => ({
  kind: 'ok',
  titles: urls.map(title),
})
const named = (urls: string[]) => answer(urls, (link) => `Title of ${link}`)

function resolve(tunes: FoundTune[], lookUp: LookUpLinks, signal = new AbortController().signal) {
  const progress: number[] = []
  const done = resolveLinks(tunes, lookUp, {
    signal,
    onProgress: ({ done: count }) => progress.push(count),
  })
  return { done, progress }
}
const titlesOf = (tunes: readonly FoundTune[]) => tunes.map(({ title }) => title)

afterEach(() => vi.useRealTimers())

describe('resolveLinks', () => {
  it('keeps the written title', async () => {
    const tunes = [linked('Lost Girl', url(1)), linked('', url(2))]
    const { done } = resolve(tunes, async (urls) =>
      answer(urls, () => 'Sally Ann (Remastered 2015)'),
    )
    const service = 'Sally Ann (Remastered 2015)'
    expect(await done).toEqual([
      { ...tunes[0], links: [{ url: url(1), title: service }] },
      // The note of the service leaves the tune's title and stays on the link.
      { ...tunes[1], title: 'Sally Ann', links: [{ url: url(2), title: service }] },
    ])
  })

  it('looks up each link once, in sets, one set after the other', async () => {
    const tunes = [...bare(LINKS_PER_REQUEST + 1), linked('Lost Girl', url(0))]
    let open = 0
    const sets: number[] = []
    const { done, progress } = resolve(tunes, async (urls) => {
      open += 1
      expect(open).toBe(1)
      sets.push(urls.length)
      await Promise.resolve()
      open -= 1
      return named(urls)
    })
    const resolved = await done
    expect(sets).toEqual([LINKS_PER_REQUEST, 1])
    expect(progress).toEqual([0, LINKS_PER_REQUEST, LINKS_PER_REQUEST + 1])
    expect(resolved.at(-1)?.links[0]?.title).toBe(`Title of ${url(0)}`)
  })

  it.each<[string, LinksOutcome]>([
    ['a failed set', { kind: 'failed' }],
    ['a set with no title in it', { kind: 'ok', titles: [' '] }],
    ['a set with an answer missing', { kind: 'ok', titles: [] }],
  ])('leaves a link without a title after %s, and goes on', async (_, first) => {
    const lookUp = vi.fn<LookUpLinks>(async (urls) => named(urls)).mockResolvedValueOnce(first)
    const resolved = await resolve(bare(LINKS_PER_REQUEST + 1), lookUp).done
    expect(resolved[0]).toMatchObject({ title: '', links: [{ title: null }] })
    expect(resolved.at(-1)?.title).toBe(`Title of ${url(LINKS_PER_REQUEST)}`)
  })

  it.each<[string, LinksOutcome[], number]>([
    ['the connection ends', [{ kind: 'offline' }], 1],
    ['a limit lasts', [{ kind: 'rate_limited', waitSeconds: null }], 1],
    ['the wait is long', [{ kind: 'rate_limited', waitSeconds: 3600 }], 1],
    ['two sets fail in a row', [{ kind: 'failed' }, { kind: 'failed' }], 2],
  ])('sends no more sets once %s', async (_, outcomes, sent) => {
    const lookUp = vi.fn<LookUpLinks>(async (urls) => named(urls))
    for (const outcome of outcomes) lookUp.mockResolvedValueOnce(outcome)
    const resolved = await resolve(bare(LINKS_PER_REQUEST * 4), lookUp).done
    expect(lookUp).toHaveBeenCalledTimes(sent)
    expect(new Set(titlesOf(resolved))).toEqual(new Set(['']))
  })

  it('waits once for a short limit, and stops at the second', async () => {
    vi.useFakeTimers()
    const limited: LinksOutcome = { kind: 'rate_limited', waitSeconds: 3 }
    const lookUp = vi
      .fn<LookUpLinks>(async () => limited)
      .mockResolvedValueOnce(limited)
      .mockImplementationOnce(async (urls) => named(urls))
    const { done } = resolve(bare(LINKS_PER_REQUEST * 3), lookUp)
    await vi.advanceTimersByTimeAsync(2_900)
    expect(lookUp).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(200)
    const titles = titlesOf(await done)
    expect(lookUp).toHaveBeenCalledTimes(3)
    expect(titles.filter((title) => title !== '')).toHaveLength(LINKS_PER_REQUEST)
  })

  it.each(['a set', 'the wait'])('stops when the person leaves during %s', async (during) => {
    vi.useFakeTimers()
    const left = new AbortController()
    const lookUp = vi.fn<LookUpLinks>(async () => {
      if (during === 'a set') left.abort()
      else setTimeout(() => left.abort(), 1_000)
      return { kind: 'rate_limited', waitSeconds: 3 }
    })
    const { done } = resolve(bare(LINKS_PER_REQUEST * 2), lookUp, left.signal)
    await vi.advanceTimersByTimeAsync(10_000)
    await done
    expect(lookUp).toHaveBeenCalledTimes(1)
  })
})

describe('linksToLookUp', () => {
  it('starts with the links of tunes that have no title', () => {
    expect(linksToLookUp([linked('Lost Girl', url(1)), linked('', url(2), url(1))])).toEqual([
      url(2),
      url(1),
    ])
  })

  it('leaves out a link with a title and one too long to send', () => {
    const titled = foundTune('Lost Girl', { links: [{ url: url(1), title: 'Lost Girl' }] })
    expect(linksToLookUp([titled, linked('', `https://x.test/${'a'.repeat(2048)}`)])).toEqual([])
  })
})
