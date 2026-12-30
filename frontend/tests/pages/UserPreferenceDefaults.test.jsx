import React from 'react'
import { screen } from '@testing-library/react'
import axios from 'axios'
import { renderWithProviders } from '../test-utils'

vi.mock('axios', async (importOriginal) => {
  const actual = await importOriginal()
  return {
    ...actual,
    default: { ...actual.default, get: vi.fn(), post: vi.fn() },
  }
})
vi.mock('../../src/utils/cippVersion', () => ({
  buildVersionedHeaders: async () => ({}),
}))
vi.mock('../../src/layouts/index', () => ({
  Layout: ({ children }) => <>{children}</>,
}))
vi.mock('../../src/components/CippComponents/CippRichTextField', () => ({
  default: () => null,
}))
vi.mock('../../src/components/CippSettings/CippOrgBookmarkSettings', () => ({
  CippOrgBookmarkSettings: () => null,
}))

import Page from '../../src/pages/cipp/settings/user-defaults/index.jsx'

describe('User Preference Defaults page', () => {
  // The new CIPP infrastructure sends an object without properties as null
  it('opens when no organisation defaults have been saved', async () => {
    axios.get.mockImplementation(async (url) => ({
      data: url.startsWith('/api/ListUserSettings')
        ? { direction: 'ltr', orgDefaults: null, enforcedSettings: [] }
        : [],
    }))

    renderWithProviders(<Page />)

    expect(await screen.findByText('Back')).toBeInTheDocument()
    expect(await screen.findByText('Save Changes')).toBeInTheDocument()
  })
})
