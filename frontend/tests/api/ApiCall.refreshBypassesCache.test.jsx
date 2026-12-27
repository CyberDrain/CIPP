import React from 'react'
import { renderHook, waitFor, act } from '@testing-library/react'
import { Provider } from 'react-redux'
import { configureStore } from '@reduxjs/toolkit'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, afterEach, describe, it, expect, vi } from 'vitest'

vi.mock('axios', () => {
  const isAxiosError = (e) => Boolean(e && e.isAxiosError)
  return {
    default: {
      get: vi.fn(),
      post: vi.fn(),
      isAxiosError,
      interceptors: { request: { use: vi.fn() } },
    },
    isAxiosError,
  }
})

import axios from 'axios'
import {
  ApiGetCallWithPagination,
  resetQueryBypassingCache,
} from '../../src/api/ApiCall'

const queryClient = new QueryClient({
  defaultOptions: { queries: { retry: false } },
})
const wrapper = ({ children }) => {
  const store = configureStore({
    reducer: { toasts: (s = { toasts: [] }) => s },
  })
  return (
    <Provider store={store}>
      <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>
    </Provider>
  )
}

const sentParams = () => axios.get.mock.calls.map(([, config]) => config.params)

beforeEach(() => {
  axios.get.mockReset()
  axios.get.mockResolvedValue({ data: { Results: [{ id: 1 }], Metadata: {} } })
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => ({ ok: true, json: async () => ({ version: 'test' }) }))
  )
})

afterEach(() => {
  vi.unstubAllGlobals()
  queryClient.clear()
})

describe('table refresh and the server response cache', () => {
  it('asks the server for fresh data on a refresh only, once', async () => {
    const key = 'ListThings-refresh'
    const { result } = renderHook(
      () =>
        ApiGetCallWithPagination({
          url: '/api/ListThings',
          queryKey: key,
          data: { tenantFilter: 'contoso.com' },
        }),
      { wrapper }
    )
    await waitFor(() => expect(result.current.isSuccess).toBe(true))

    await act(() => resetQueryBypassingCache(queryClient, key))
    await waitFor(() => expect(axios.get).toHaveBeenCalledTimes(2))

    await act(() => queryClient.refetchQueries({ queryKey: [key] }))
    await waitFor(() => expect(axios.get).toHaveBeenCalledTimes(3))

    expect(sentParams().map((p) => p.InvalidateCIPPCache)).toEqual([
      undefined,
      true,
      undefined,
    ])
    expect(sentParams()[1].tenantFilter).toBe('contoso.com')
  })
})
