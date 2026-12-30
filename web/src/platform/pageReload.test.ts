import { expect, it, vi } from 'vitest'
import { holdPageReload, reloadOnceFree } from './pageReload'

it('reloads at once while nothing holds the page', () => {
  const reload = vi.fn()
  reloadOnceFree(reload)
  expect(reload).toHaveBeenCalledOnce()
})

it('reloads once, after every screen that holds the page has let go', async () => {
  const reload = vi.fn()
  const releaseFirst = holdPageReload()
  const releaseSecond = holdPageReload()
  reloadOnceFree(reload)
  reloadOnceFree(reload)
  releaseFirst()
  releaseFirst()
  await Promise.resolve()
  expect(reload).not.toHaveBeenCalled()
  releaseSecond()
  // A screen that holds the page again in the same step keeps it.
  const releaseThird = holdPageReload()
  await Promise.resolve()
  expect(reload).not.toHaveBeenCalled()
  releaseThird()
  await Promise.resolve()
  expect(reload).toHaveBeenCalledOnce()
})
