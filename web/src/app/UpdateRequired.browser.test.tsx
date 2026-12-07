import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { RELOAD, UPDATE_BODY, UPDATE_TITLE } from '../features/account/keptDataCopy'
import { UpdateRequired } from './UpdateRequired'

describe('UpdateRequired', () => {
  it('explains the update and reloads the page from its button', async () => {
    const reload = vi.fn()
    render(<UpdateRequired reload={reload} />)

    expect(screen.getByRole('heading', { name: UPDATE_TITLE })).toBeTruthy()
    expect(screen.getByText(UPDATE_BODY)).toBeTruthy()
    await userEvent.click(screen.getByRole('button', { name: RELOAD }))
    expect(reload).toHaveBeenCalledOnce()
  })
})
