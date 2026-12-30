import { afterEach, describe, expect, it, vi } from 'vitest'
import type { LinksOutcome } from '../../../sync/types'
import { foundTune, type FoundTune } from '../foundTune'
import { IMPORT_LIMIT } from '../review/reviewModel'
import {
  LINKS_PER_REQUEST,
  linksToLookUp,
  nameByLinks,
  resolveLinks,
  type AnsweredLinks,
  type LookUpLinks,
} from './resolveLinks'

const url = (n: number) => `https://youtu.be/${n}`
const linked = (title: string, ...urls: string[]) =>
  foundTune(title, { links: urls.map((link) => ({ url: link, title: null })) })
/** The tune after the person cleared its title in the review. */
const cleared = (tune?: FoundTune): FoundTune => ({ ...tune!, title: '' })
/** Tunes with no title and one link each. */
const bare = (count: number) => Array.from({ length: count }, (_, n) => linked('', url(n)))

const names = (
  title: string | null,
  track_title: string | null = null,
  performer: string | null = null,
) => ({
  title,
  track_title,
  performer,
})
const named = (urls: string[]): LinksOutcome => ({
  kind: 'ok',
  links: urls.map((link) => names(`Title of ${link}`)),
})

function resolve(
  tunes: FoundTune[],
  lookUp: LookUpLinks,
  signal = new AbortController().signal,
  answered: AnsweredLinks = new Map(),
) {
  const progress: number[] = []
  const done = resolveLinks(tunes, lookUp, {
    signal,
    answered,
    onProgress: ({ done: count }) => progress.push(count),
  })
  return { done, progress }
}
const titlesOf = (tunes: readonly FoundTune[]) => tunes.map(({ title }) => title)

afterEach(() => vi.useRealTimers())

describe('resolveLinks', () => {
  it.each([
    ['the written title', linked('Lost Girl', url(1))],
    ['no title once the written one is cleared', cleared(linked('Lost Girl', url(1)))],
    [
      'no title once the one from a link is cleared',
      cleared(
        ...nameByLinks([linked('', url(1), url(3))], new Map([[url(1), names('Lost Girl')]])),
      ),
    ],
  ])('keeps %s, and names a tune that had none', async (_, tune) => {
    const lookUp = vi.fn<LookUpLinks>(async (urls) => named(urls))
    const [kept, looked] = await resolve([tune, linked('', url(2))], lookUp).done
    expect(lookUp.mock.calls.map(([urls]) => urls)).toEqual([[url(2)]])
    expect(kept).toEqual(tune)
    expect(looked?.title).toBe(`Title of ${url(2)}`)
  })

  it.each([
    [
      'the name of the track, and its performer',
      { title: 'Tommy Jarrell - Sally Ann', track_title: 'Sally Ann (Live)', performer: 'Tommy' },
      { title: 'Sally Ann', performer: 'Tommy' },
    ],
    [
      'the title when the service names no track',
      { title: 'Sally Ann (Live)', track_title: null, performer: null },
      { title: 'Sally Ann', performer: null },
    ],
  ])('names a tune by %s, and the link by its title', async (_, link, tune) => {
    const { done } = resolve([linked('', url(1))], async () => ({ kind: 'ok', links: [link] }))
    expect((await done)[0]).toMatchObject({ ...tune, links: [{ url: url(1), title: link.title }] })
  })

  it('looks up each link once, in sets, one set after the other', async () => {
    const tunes = [...bare(LINKS_PER_REQUEST + 1), linked('', url(0))]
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
    ['a set with no title in it', { kind: 'ok', links: [names(' ')] }],
    ['a set with an answer missing', { kind: 'ok', links: [] }],
  ])('leaves a link without a title after %s, and goes on', async (_, first) => {
    const lookUp = vi.fn<LookUpLinks>(async (urls) => named(urls)).mockResolvedValueOnce(first)
    const resolved = await resolve(bare(LINKS_PER_REQUEST + 1), lookUp).done
    expect(resolved[0]).toMatchObject({ title: '', links: [{ title: null }] })
    expect(resolved.at(-1)?.title).toBe(`Title of ${url(LINKS_PER_REQUEST)}`)
  })

  it('asks again only for links with no answer, and keeps the names it has', async () => {
    const answered: AnsweredLinks = new Map()
    const { signal } = new AbortController()
    const lookUp = vi
      .fn<LookUpLinks>(async (urls) => named(urls))
      .mockResolvedValueOnce({
        kind: 'ok',
        links: bare(LINKS_PER_REQUEST).map((_, index) => names(index === 0 ? null : 'Sally Ann')),
      })
      .mockResolvedValueOnce({ kind: 'offline' })
    const tunes = bare(LINKS_PER_REQUEST + 1)
    await resolve(tunes, lookUp, signal, answered).done
    lookUp.mockClear()
    const again = await resolve(tunes, lookUp, signal, answered).done
    expect(lookUp.mock.calls.map(([urls]) => urls)).toEqual([[url(LINKS_PER_REQUEST)]])
    expect(titlesOf(again).slice(0, 2)).toEqual(['', 'Sally Ann'])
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
  it('leaves out a link with a title and one too long to send', () => {
    const titled = foundTune('', { links: [{ url: url(1), title: 'Lost Girl' }] })
    expect(linksToLookUp([titled, linked('', `https://x.test/${'a'.repeat(2048)}`)])).toEqual([])
  })

  it('takes no link of a tune past the import limit', async () => {
    const tunes = [
      ...Array.from({ length: IMPORT_LIMIT - 1 }, () => foundTune('Lost Girl')),
      ...bare(3),
    ]
    expect(linksToLookUp(tunes)).toEqual([url(0)])
    const resolved = await resolve(tunes, async (urls) => named(urls)).done
    // The review counts the tunes that it leaves out.
    expect(resolved).toHaveLength(tunes.length)
  })
})
