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

const userWith = (badge, jobTitle) => ({
  id: 'u1',
  displayName: 'Test User',
  username: 'test',
  jobTitle,
  assignedLicenses: [],
  ext_test: { badge },
})
const mappings = {
  Results: [
    {
      manualEntryFieldLabel: 'Badge',
      customDataAttribute: { value: 'ext_test.badge', addedFields: { dataType: 'String' } },
    },
    {
      manualEntryFieldLabel: 'Has badge',
      customDataAttribute: { value: 'ext_test.hasBadge', addedFields: { dataType: 'Boolean' } },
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
    if (url.startsWith('/api/ListUsers?UserId=')) return { data: [stored] }
    if (url.startsWith('/api/ListCustomDataMappings')) return { data: mappings }
    return { data: [] }
  })
  axios.post.mockReset().mockResolvedValue({ data: { Results: ['Success'] } })
})

it('shows the stored custom data, not the copy from when the user was opened before', async () => {
  const queryClient = new QueryClient()
  stored = userWith('old')
  openPage(queryClient)
  expect(await badge()).toHaveValue('old')
  cleanup()

  stored = userWith('new')
  openPage(queryClient)
  await waitFor(() => expect(queryClient.getQueryData(['ListUsers-u1'])[0].ext_test.badge).toBe('new'))
  expect(await badge()).toHaveValue('new')
})

it('reports an emptied custom data field and keeps it empty when the save is not read back yet', async () => {
  stored = userWith('old')
  openPage(new QueryClient())
  fireEvent.change(await badge(), { target: { value: '' } })
  fireEvent.click(screen.getByRole('button', { name: 'Submit' }))
  await waitFor(() => expect(axios.post).toHaveBeenCalledTimes(1))
  expect(axios.post.mock.calls[0][1].clearProperties).toEqual(['customData.ext_test.badge'])

  // The page reads the user again after a save, here with a custom data value Graph still has as old.
  stored = userWith('old', 'changed')
  await waitFor(
    () => expect(screen.getByRole('textbox', { name: 'Job Title' })).toHaveValue('changed'),
    { timeout: 4000 }
  )
  expect(await badge()).toHaveValue('')
})

it('does not report custom data without a value as emptied', async () => {
  stored = userWith(null, 'job')
  openPage(new QueryClient())
  await badge()
  const type = (name, value) =>
    fireEvent.change(screen.getByRole('textbox', { name }), { target: { value } })
  type('Last Name', 'New')
  type('Job Title', 'other')
  type('Job Title', 'job')
  fireEvent.click(screen.getByRole('button', { name: 'Submit' }))
  await waitFor(() => expect(axios.post).toHaveBeenCalledTimes(1))
  expect(axios.post.mock.calls[0][1]).not.toHaveProperty('clearProperties')
  expect(axios.post.mock.calls[0][1]).not.toHaveProperty('customData')
})
