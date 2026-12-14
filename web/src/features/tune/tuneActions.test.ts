import { expect, it } from 'vitest'
import { tuneActions, type TuneActionState } from './tuneActions'

const idle = { kind: 'recording', loaded: false, playing: false } as const

it.each<[string, TuneActionState, ReturnType<typeof tuneActions>]>([
  ['a new tune, with nothing to play', { main: null, practiceable: false }, []],
  [
    'a tune with only links',
    { main: { kind: 'link', control: 'play' }, practiceable: false },
    ['play'],
  ],
  ['a tune with one recording', { main: idle, practiceable: true }, ['play', 'practice']],
  [
    'a tune whose recording plays',
    { main: { kind: 'recording', loaded: true, playing: true }, practiceable: true },
    ['pause', 'practice'],
  ],
  [
    'a tune whose recording is loaded and paused',
    { main: { kind: 'recording', loaded: true, playing: false }, practiceable: true },
    ['play', 'practice'],
  ],
  [
    'a tune whose embedded link plays',
    { main: { kind: 'link', control: 'close' }, practiceable: false },
    ['stop'],
  ],
  [
    'a tune whose link opens on its own site',
    { main: { kind: 'link', control: 'open' }, practiceable: false },
    ['open'],
  ],
])('%s', (_, state, expected) => {
  expect(tuneActions(state)).toEqual(expected)
})
