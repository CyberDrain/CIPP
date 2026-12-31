import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import axios from 'axios'
import { renderWithProviders } from '../../test-utils'
import { CippAppServiceDomains } from '../../../src/components/CippSettings/CippAppServiceDomains'

vi.mock('axios', () => ({ default: { get: vi.fn(), post: vi.fn() }, isAxiosError: () => false }))
vi.mock('../../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({ isHosted: false }),
}))
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ cardButton }) => cardButton,
}))

const button = (name) => screen.getByRole('button', { name })
const bindingCalls = () =>
  axios.post.mock.calls.map(([, data]) => data).filter((data) => data.Action === 'AddBinding')

describe('CippAppServiceDomains add wizard', () => {
  beforeEach(() => vi.clearAllMocks())

  it.each([
    ['issued', true],
    ['still being issued', false],
  ])('starts over for a second hostname when the first certificate is %s', async (_, Secured) => {
    axios.get.mockResolvedValue({ data: { Results: { Domains: [] } } })
    axios.post.mockImplementation(async (url, { Action, Hostname }) => ({
      data: {
        CheckDns: { Results: { CanProceed: true, AliasType: 'CNAME', Records: [] } },
        AddBinding: { Results: `Custom domain '${Hostname}' bound to the App Service.` },
        AddCertificate: { Results: `Certificate for '${Hostname}' requested.`, Secured },
      }[Action],
    }))
    const user = userEvent.setup()
    renderWithProviders(<CippAppServiceDomains />)

    const toBindingStep = async (hostname) => {
      const field = screen.getByLabelText('Custom domain')
      await user.clear(field)
      await user.type(field, hostname)
      await user.click(button('Check DNS'))
      await waitFor(() => expect(button('Next')).toBeEnabled())
      await user.click(button('Next'))
    }

    await user.click(button('Add Custom Domain'))
    await toBindingStep('one.contoso.com')
    await user.click(button('Create binding'))
    await user.click(await screen.findByRole('button', { name: /Provision certificate/ }))
    await screen.findByText(/Certificate for 'one\.contoso\.com' requested/)
    await user.click(button('Back'))
    await user.click(button('Back'))

    await toBindingStep('two.contoso.com')
    expect(screen.queryByText(/The hostname binding for/)).not.toBeInTheDocument()
    expect(screen.queryByText(/one\.contoso\.com/)).not.toBeInTheDocument()

    await user.click(button('Create binding'))
    expect(await screen.findByRole('button', { name: /Provision certificate/ })).toBeEnabled()
    expect(screen.queryByText(/one\.contoso\.com/)).not.toBeInTheDocument()
    expect(bindingCalls().map((data) => data.Hostname)).toEqual([
      'one.contoso.com',
      'two.contoso.com',
    ])
  }, 30000)
})
