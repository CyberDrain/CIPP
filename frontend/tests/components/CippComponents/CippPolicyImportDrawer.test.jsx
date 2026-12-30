import React from 'react'
import { screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, apiCallMock, getResult } from '../../mocks/api-call'
import { CippPolicyImportDrawer } from '../../../src/components/CippComponents/CippPolicyImportDrawer'

vi.mock('../../../src/api/ApiCall', () => apiCallMock())
vi.mock('../../../src/components/CippComponents/CippTemplateCatalog', () => ({
  CippTemplateCatalog: ({ typeFilter }) => <div>catalog: {typeFilter.join(', ')}</div>,
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, children }) => (visible ? <div>{children}</div> : null),
}))

const idle = getResult({ isSuccess: false })

const openDrawer = async (mode) => {
  api.get = idle
  renderWithProviders(<CippPolicyImportDrawer mode={mode} />)
  await userEvent.setup().click(screen.getByRole('button', { name: 'Browse Catalog' }))
}

describe('CippPolicyImportDrawer sources', () => {
  // standards templates belong to CIPP, not to a tenant: importing one "from a tenant" saved an
  // empty template without a name
  it('offers only the community catalog for standards templates', async () => {
    await openDrawer('Standards')

    expect(screen.getByText('catalog: StandardsTemplate, StandardsTemplateV2')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'From a Tenant' })).not.toBeInTheDocument()
  })

  it.each(['Intune', 'ConditionalAccess'])('keeps the tenant source for %s', async (mode) => {
    await openDrawer(mode)

    expect(screen.getByRole('button', { name: 'From a Tenant' })).toBeInTheDocument()
  })
})
