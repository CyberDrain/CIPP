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
import { ApiGetCallWithPagination, ApiPostCall } from '../../src/api/ApiCall'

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

const getsFor = (url) => axios.get.mock.calls.filter(([u]) => u === url).length

beforeEach(() => {
  axios.get.mockReset()
  axios.post.mockReset()
  axios.get.mockResolvedValue({ data: [{ id: 1 }] })
  axios.post.mockResolvedValue({ data: { Results: 'ok' } })
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => ({ ok: true, json: async () => ({ version: 'test' }) }))
  )
})

afterEach(() => {
  vi.unstubAllGlobals()
  queryClient.clear()
})

const renderTables = async () => {
  const cached = renderHook(
    () =>
      ApiGetCallWithPagination({
        url: '/api/ListMailboxRules?UseReportDB=true',
        queryKey: 'ListMailboxRules-contoso.com-true',
        data: { tenantFilter: 'contoso.com' },
      }),
    { wrapper }
  )
  const live = renderHook(
    () =>
      ApiGetCallWithPagination({
        url: '/api/ListMailboxRulesLive',
        queryKey: 'ListMailboxRules-contoso.com-false',
        data: { tenantFilter: 'contoso.com' },
      }),
    { wrapper }
  )
  await waitFor(() => expect(cached.result.current.isSuccess).toBe(true))
  await waitFor(() => expect(live.result.current.isSuccess).toBe(true))
}

const runAction = async (url) => {
  const { result } = renderHook(() => ApiPostCall({ relatedQueryKeys: ['ListMailboxRules*'] }), {
    wrapper,
  })
  await act(() => result.current.mutateAsync({ url, data: {} }))
}

describe('actions and cached tables', () => {
  it('reloads live tables but leaves cached tables alone', async () => {
    await renderTables()

    await runAction('/api/ExecDisableUser')
    await waitFor(() => expect(getsFor('/api/ListMailboxRulesLive')).toBe(2), { timeout: 3000 })

    expect(getsFor('/api/ListMailboxRules?UseReportDB=true')).toBe(1)
  })

  it('reloads cached tables after an action that updates the cache', async () => {
    await renderTables()

    await runAction('/api/ExecSetMailboxRule')
    await waitFor(
      () => expect(getsFor('/api/ListMailboxRules?UseReportDB=true')).toBe(2),
      { timeout: 3000 }
    )
  })
})
