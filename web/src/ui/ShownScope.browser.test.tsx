import { render } from '@testing-library/react'
import { expect, it } from 'vitest'
import { ShownScope, useScopeShown } from './ShownScope'

function Reports() {
  return <output>{useScopeShown() ? 'shown' : 'hidden'}</output>
}

it.each([
  [true, true, 'shown'],
  [true, false, 'hidden'],
  [false, true, 'hidden'],
  [false, false, 'hidden'],
])('reports outer %s and inner %s as %s', (outer, inner, expected) => {
  const { container } = render(
    <ShownScope shown={outer}>
      <ShownScope shown={inner}>
        <Reports />
      </ShownScope>
    </ShownScope>,
  )
  expect(container.textContent).toBe(expected)
})
