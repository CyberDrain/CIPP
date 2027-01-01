import React from 'react'
import { it, expect, vi } from 'vitest'
import { render, screen, fireEvent } from '@testing-library/react'
import { Provider } from 'react-redux'
import { configureStore } from '@reduxjs/toolkit'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { SettingsContext } from '../../src/contexts/settings-context'
import { settingsWith } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('axios', () => ({
  default: { get: vi.fn(), post: vi.fn() },
  isAxiosError: () => false,
}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ title, children }) => (
    <div>
      <h4>{title}</h4>
      {children}
    </div>
  ),
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({
  CippUserSwitcher: () => null,
}))
vi.mock('../../src/components/CippComponents/CippFormComponent', () => ({
  default: () => null,
}))
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ data }) =>
    data.map((row) => <div key={row.displayName}>{row.displayName}</div>),
}))

import axios from 'axios'
import Page from '../../src/pages/identity/administration/users/user/conditional-access.jsx'

const store = configureStore({
  reducer: { toasts: (state = { toasts: [] }) => state },
})
const queryClient = new QueryClient({
  defaultOptions: { queries: { retry: false } },
})
const settings = settingsWith()
const Wrapper = ({ children }) => (
  <Provider store={store}>
    <QueryClientProvider client={queryClient}>
      <SettingsContext.Provider value={settings}>
        {children}
      </SettingsContext.Provider>
    </QueryClientProvider>
  </Provider>
)

it('clears the test result when another user is opened', async () => {
  axios.get.mockImplementation(async (url) => {
    const id = new URLSearchParams(url.split('?')[1]).get('UserId')
    return {
      data: [
        {
          id,
          displayName: `User ${id}`,
          createdDateTime: '2026-01-01T00:00:00Z',
        },
      ],
    }
  })
  axios.post.mockImplementation(async (url, data) => ({
    data: {
      Results: { value: [{ displayName: `Policy for ${data.userId.value}` }] },
    },
  }))

  router.query = { userId: 'a' }
  const { rerender } = render(<Page />, { wrapper: Wrapper })
  fireEvent.click(await screen.findByRole('button', { name: 'Test policies' }))
  expect(await screen.findByText('Policy for a')).toBeInTheDocument()

  router.query = { userId: 'b' }
  rerender(<Page />)
  expect(await screen.findByText('User b')).toBeInTheDocument()
  expect(screen.queryByText('Policy for a')).not.toBeInTheDocument()

  fireEvent.click(screen.getByRole('button', { name: 'Test policies' }))
  expect(await screen.findByText('Policy for b')).toBeInTheDocument()
})
