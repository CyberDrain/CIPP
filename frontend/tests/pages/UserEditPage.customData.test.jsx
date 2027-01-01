import React from 'react'
import { beforeEach, expect, it, vi } from 'vitest'
import axios from 'axios'
import { cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('axios', () => ({
  default: { get: vi.fn(), post: vi.fn() },
  isAxiosError: () => false,
}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({ CippUserSwitcher: () => null }))
vi.mock('../../src/components/CippComponents/CippFormLicenseSelector', () => ({
  CippFormLicenseSelector: () => null,
  getLicenseOptionLabel: (sku) => sku.skuId,
  licenseRequestData: {},
}))
vi.mock('../../src/components/CippComponents/CippFormDomainSelector', () => ({
  CippFormDomainSelector: () => null,
}))

import Page from '../../src/pages/identity/administration/users/user/edit.jsx'

const userWith = (badge) => ({
  id: 'u1',
  displayName: 'Test User',
  username: 'test',
  assignedLicenses: [],
  ext_test: { badge },
})
const mappings = {
  Results: [
    {
      manualEntryFieldLabel: 'Badge',
      customDataAttribute: { value: 'ext_test.badge', addedFields: { dataType: 'String' } },
    },
  ],
}

let stored
const openPage = (queryClient) =>
  renderWithProviders(
    <QueryClientProvider client={queryClient}>
      <Page />
    </QueryClientProvider>
  )
const badge = () => screen.findByRole('textbox', { name: 'Badge' })

beforeEach(() => {
  router.query = { userId: 'u1' }
  axios.get.mockImplementation(async (url) => {
    if (url.startsWith('/api/ListUsers?UserId=')) return { data: [userWith(stored)] }
    if (url.startsWith('/api/ListCustomDataMappings')) return { data: mappings }
    return { data: [] }
  })
  axios.post.mockReset().mockResolvedValue({ data: { Results: ['Success'] } })
})

it('shows the stored custom data, not the copy from when the user was opened before', async () => {
  const queryClient = new QueryClient()
  stored = 'old'
  openPage(queryClient)
  expect(await badge()).toHaveValue('old')
  cleanup()

  stored = 'new'
  openPage(queryClient)
  await waitFor(() => expect(queryClient.getQueryData(['ListUsers-u1'])[0].ext_test.badge).toBe('new'))
  expect(await badge()).toHaveValue('new')
})
