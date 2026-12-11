import { describe, expect, it } from 'vitest'
import { linkRow, recordingRow } from '../../test/rows'
import { playlistContents, tuneContents } from './queueContents'

const tune = tuneContents({
  tuneId: 't1',
  name: 'Tune 1',
  recordings: [
    recordingRow('held', { tune_id: 't1' }),
    recordingRow('on-server', { tune_id: 't1', state: 'ready' }),
  ],
  links: [
    linkRow('spotify', 't1', { provider: 'spotify', provider_ref: 'track:abc' }),
    linkRow('site', 't1'),
  ],
  held: new Set(['held']),
  files: new Map(),
})

describe('tuneContents', () => {
  it.each([
    { key: 'recording:held', online: false, plays: true, item: { kind: 'recording', id: 'held' } },
    { key: 'recording:held', online: true, plays: false, item: null },
    { key: 'recording:on-server', online: false, plays: true, item: null },
    {
      key: 'recording:on-server',
      online: true,
      plays: true,
      item: { kind: 'recording', id: 'on-server' },
    },
    { key: 'link:spotify', online: true, plays: false, item: { kind: 'link', id: 'spotify' } },
    { key: 'link:spotify', online: false, plays: true, item: null },
    { key: 'link:site', online: true, plays: true, item: null },
    { key: 'link:gone', online: true, plays: true, item: null },
  ])('$key online=$online plays=$plays gives $item', ({ key, online, plays, item }) => {
    expect(tune.itemFor(key, { online, plays: () => plays })).toEqual(item)
  })
})

describe('playlistContents', () => {
  const entry = (tuneId: string, links: ReturnType<typeof linkRow>[]) => ({
    tuneId,
    pin: { recordingId: null, linkId: null },
    recordings: [],
    links,
  })
  const list = playlistContents({
    name: 'Thursday jam',
    entries: [
      entry('embedded', [
        linkRow('spotify', 'embedded', { provider: 'spotify', provider_ref: 'track:abc' }),
      ]),
      entry('site-only', [linkRow('site', 'site-only')]),
    ],
    held: new Set(),
    tunes: new Map(),
  })

  it.each([
    { key: 'embedded', online: true, item: { kind: 'link', id: 'spotify' } },
    { key: 'embedded', online: false, item: null },
    { key: 'site-only', online: true, item: null },
  ])('a link-only tune $key online=$online gives $item', ({ key, online, item }) => {
    expect(list.itemFor(key, { online, plays: () => true })).toEqual(item)
  })
})
