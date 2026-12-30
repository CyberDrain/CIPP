import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, children, footer }) =>
    visible ? (
      <div>
        {children}
        {footer}
      </div>
    ) : null,
}))

import { CippAppTemplateDrawer } from '../../../src/components/CippComponents/CippAppTemplateDrawer'

const system = () => screen.getByRole('switch', { name: /Install as system/i })
const restart = () => screen.getByRole('switch', { name: 'Disable Restart' })

describe('CippAppTemplateDrawer', () => {
  // the sections of the other types share these switches, and clear them when hidden
  it('adds an app as system by default, and keeps the switches off when that app is edited', async () => {
    const none = getResult({ isSuccess: false })
    api.get = () => none
    api.post = postResult()
    const user = userEvent.setup()
    renderWithProviders(<CippAppTemplateDrawer />)
    await user.click(screen.getByRole('button', { name: 'Create Template' }))
    await user.click(screen.getByRole('combobox', { name: 'Select Application Type' }))
    await user.click(await screen.findByRole('option', { name: 'Chocolatey App' }))
    expect(system()).toBeChecked()
    expect(restart()).toBeChecked()

    await user.click(system())
    await user.click(restart())
    await user.type(screen.getByRole('textbox', { name: 'Application Name' }), 'Notes')
    await user.click(screen.getByRole('button', { name: 'Add App to Template' }))
    await user.click(within(screen.getByRole('listitem')).getAllByRole('button')[0])

    await waitFor(() =>
      expect(screen.getByRole('textbox', { name: 'Application Name' })).toHaveValue('Notes')
    )
    expect(system()).not.toBeChecked()
    expect(restart()).not.toBeChecked()
  }, 60000)
})
