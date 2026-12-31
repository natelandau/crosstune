import { expect, it } from 'vitest'
import { renderHookWithProviders } from '../test/render'
import { useOnTop, useOverlayClaim } from './overlayClaim'

it('is on top only while it is the latest claim still held', async () => {
  const under = renderHookWithProviders(() => useOverlayClaim({ coversShell: true }))
  await expect.poll(() => under.result.current()).toBe(true)

  const over = renderHookWithProviders(
    ({ active }: { active: boolean }) => useOverlayClaim({ active }),
    {
      initialProps: { active: true },
    },
  )
  await expect.poll(() => over.result.current()).toBe(true)
  await expect.poll(() => under.result.current()).toBe(false)

  over.rerender({ active: false })
  await expect.poll(() => over.result.current()).toBe(false)
  await expect.poll(() => under.result.current()).toBe(true)

  under.unmount()
  await expect.poll(() => under.result.current()).toBe(false)
})

it('reports being on top as state, so an overlay can wait for one stacked over it', async () => {
  const under = renderHookWithProviders(() => {
    const isTop = useOverlayClaim()
    return useOnTop(isTop)
  })
  await expect.poll(() => under.result.current).toBe(true)

  const over = renderHookWithProviders(() => useOverlayClaim())
  await expect.poll(() => under.result.current).toBe(false)

  over.unmount()
  await expect.poll(() => under.result.current).toBe(true)
})
