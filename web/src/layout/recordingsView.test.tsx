import { act, renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { MemoryRouter, useLocation, useNavigationType } from 'react-router'
import { describe, expect, it } from 'vitest'
import {
  keepRecordingsView,
  useRecordingsView,
  withRecordingsView,
  type RecordingsView,
} from './recordingsView'

describe('withRecordingsView', () => {
  it.each<[string, RecordingsView, string]>([
    ['/recordings', 'map', '/recordings?view=map'],
    ['/recordings', 'list', '/recordings'],
    ['/recordings?view=map', 'list', '/recordings'],
    ['/recordings/recording/r1?view=map', 'map', '/recordings/recording/r1?view=map'],
  ])('writes %s as %s', (path, view, expected) => {
    expect(withRecordingsView(path, view)).toBe(expected)
  })
})

describe('keepRecordingsView', () => {
  it.each([
    ['/recordings/t1', '?view=map', '/recordings/t1?view=map'],
    ['/recordings/recording/r1', '', '/recordings/recording/r1'],
    ['/catalog/t1', '?view=map', '/catalog/t1'],
  ])('writes %s, opened beside "%s", as %s', (path, search, expected) => {
    expect(keepRecordingsView(path, search)).toBe(expected)
  })
})

describe('useRecordingsView', () => {
  it('reads the address, and replaces it keeping what the entry holds', () => {
    const wrapper = ({ children }: { children: ReactNode }) => (
      <MemoryRouter initialEntries={[{ pathname: '/recordings', state: { kept: true } }]}>
        {children}
      </MemoryRouter>
    )
    const { result } = renderHook(
      () => ({ view: useRecordingsView(), location: useLocation(), type: useNavigationType() }),
      { wrapper },
    )
    expect(result.current.view[0]).toBe('list')
    act(() => result.current.view[1]('map'))
    expect(result.current.view[0]).toBe('map')
    expect(result.current.location).toMatchObject({ search: '?view=map', state: { kept: true } })
    expect(result.current.type).toBe('REPLACE')
    act(() => result.current.view[1]('list'))
    expect(result.current.location.search).toBe('')
  })
})
