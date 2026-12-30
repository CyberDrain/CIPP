import { act, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { expect, it, vi } from 'vitest'
import { renderWithProviders } from '../../test-utils'

vi.mock('axios', () => ({
  default: { get: vi.fn(), interceptors: { request: { use: vi.fn() } } },
  isAxiosError: (error) => Boolean(error?.response),
}))
vi.mock('../../../src/utils/cippVersion', () => ({
  buildVersionedHeaders: async () => ({}),
}))

import axios from 'axios'
import { CippSharePointVersionCleanupFields } from '../../../src/components/CippComponents/CippSharePointVersionCleanupFields'

const Host = () => {
  const formHook = useForm({ defaultValues: { BatchDeleteMode: '2' } })
  const [open, setOpen] = useState(true)
  return (
    <>
      <button onClick={() => setOpen(!open)}>toggle</button>
      {open && (
        <CippSharePointVersionCleanupFields
          formHook={formHook}
          tenantFilter="contoso.com"
          siteUrl="https://contoso.sharepoint.com/sites/Alpha"
        />
      )}
    </>
  )
}

const policy = (MajorVersionLimit) => ({
  data: {
    Results: {
      InheritVersionPolicyFromTenant: false,
      EnableAutoExpirationVersionTrim: false,
      MajorVersionLimit,
      ExpireVersionsAfterDays: 0,
    },
  },
})

it('shows the version policy the site has now, also after it was changed', async () => {
  axios.get.mockResolvedValue(policy(150))
  const user = userEvent.setup()
  renderWithProviders(<Host />)
  expect(await screen.findByText('150 major versions')).toBeInTheDocument()

  await user.click(screen.getByText('toggle'))
  let finish
  axios.get.mockImplementation(() => new Promise((r) => (finish = r)))
  await user.click(screen.getByText('toggle'))
  // the old limit must not pass for the current one while the new one loads
  expect(screen.queryByText('150 major versions')).toBeNull()
  await act(async () => finish(policy(300)))
  expect(await screen.findByText('300 major versions')).toBeInTheDocument()
})
