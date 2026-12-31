import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, postResult } from '../../mocks/api-call'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
// jsdom has no layout, so the real table's virtualizer renders no rows
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ data = [], actions }) =>
    data.map((row) => (
      <button key={row.siteName} onClick={() => actions[0].customFunction(row)}>
        delete {row.siteName}
      </button>
    )),
}))

import { CippWizard } from '../../../src/components/CippWizard/CippWizard'
import { CippWizardCSVImport } from '../../../src/components/CippWizard/CippWizardCSVImport'
import { CippWizardConfirmation } from '../../../src/components/CippWizard/CippWizardConfirmation'

const steps = [
  {
    description: 'Upload CSV',
    component: CippWizardCSVImport,
    componentProps: { name: 'bulkSites', fields: ['siteName', 'siteOwner'] },
  },
  { description: 'Confirmation', component: CippWizardConfirmation },
]

const nextStep = () => screen.getByRole('button', { name: 'Next Step' })
const row = (siteName) =>
  screen.queryByRole('button', { name: `delete ${siteName}` })

describe('CippWizardCSVImport', () => {
  let post

  beforeEach(() => {
    post = postResult()
    api.post = () => post
  })

  it('keeps and submits the imported rows after Back, with rows added and deleted there', async () => {
    const user = userEvent.setup()
    const { container } = renderWithProviders(
      <CippWizard steps={steps} postUrl="/api/AddSiteBulk" />
    )

    const csv =
      'siteName,siteOwner\nSales,a@contoso.com\nFinance,b@contoso.com\n'
    await user.upload(
      container.querySelector('input[type="file"]'),
      new File([csv], 'sites.csv', { type: 'text/csv' })
    )
    await waitFor(() => expect(row('Sales')).toBeInTheDocument())
    await user.click(nextStep())
    await user.click(await screen.findByRole('button', { name: 'Back' }))
    expect(row('Sales')).toBeInTheDocument()
    expect(row('Finance')).toBeInTheDocument()

    await user.click(row('Sales'))
    await user.click(screen.getByRole('button', { name: 'Add Item' }))
    const [siteName, siteOwner] = screen.getAllByRole('textbox')
    await user.type(siteName, 'Support')
    await user.type(siteOwner, 'c@contoso.com')
    await user.click(screen.getByRole('button', { name: 'Add' }))
    await user.click(await screen.findByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(post.mutate.mock.calls[0][0].data.bulkSites).toEqual([
      { siteName: 'Finance', siteOwner: 'b@contoso.com' },
      { siteName: 'Support', siteOwner: 'c@contoso.com' },
    ])
  })

  it('does not go on without rows, also after the last one is deleted', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippWizard
        steps={steps}
        postUrl="/api/AddSiteBulk"
        initialState={{ bulkSites: [{ siteName: 'Sales' }] }}
      />
    )

    await waitFor(() => expect(nextStep()).toBeEnabled())
    await user.click(row('Sales'))
    expect(nextStep()).toBeDisabled()
  })
})
