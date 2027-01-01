import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'
import { ApiGetCall, ApiPostCall } from '../../src/api/ApiCall'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))

import Page from '../../src/pages/security/safelinks/safelinks/edit'

// Exchange returns the policy with a Name, not a PolicyName, and the state as text
const details = (description, rule = {}) => ({
  Results: {
    Policy: {
      Name: 'Sales',
      AdminDisplayName: description,
      EnableSafeLinksForEmail: true,
      DoNotRewriteUrls: [],
    },
    Rule: {
      Name: 'Sales_Rule',
      State: 'Enabled',
      Priority: 1,
      SentTo: ['user@contoso.com'],
      ...rule,
    },
  },
})
const noData = getResult({ data: undefined })
const emptyList = paginatedResult([])

// Answers like react-query: one result per query key, whatever URL asked for it first
const serve = (resultFor) => {
  const cache = {}
  api.get = (opts) =>
    opts.url?.startsWith('/api/ListSafeLinksPolicyDetails')
      ? (cache[opts.queryKey] ??= resultFor(opts.url))
      : noData
}

const renderPage = (currentTenant = 'contoso.com') =>
  renderWithProviders(<Page />, { settings: settingsWith({ currentTenant }) })

describe('Edit Safe Links policy page', () => {
  let post

  beforeEach(() => {
    router.query = { PolicyName: 'Sales', RuleName: 'Sales_Rule' }
    post = postResult({ isIdle: true })
    api.post = () => post
    api.paginated = () => emptyList
  })

  it('shows the policy of the selected tenant, not a same-named one opened before', async () => {
    serve((url) =>
      getResult({
        data: details(url.includes('fabrikam.com') ? 'Fabrikam policy' : 'Contoso policy'),
      })
    )
    const first = renderPage('contoso.com')
    await screen.findByDisplayValue('Contoso policy')
    first.unmount()

    renderPage('fabrikam.com')
    expect(await screen.findByDisplayValue('Fabrikam policy')).toBeInTheDocument()
  })

  it.each([
    ['is loading', getResult({ isSuccess: false, isFetching: true, isLoading: true })],
    // a row action may have changed the rule since these values were cached
    [
      'is being refreshed from cached values',
      getResult({ data: details('x'), isFetching: true }),
    ],
    ['failed to load', getResult({ isSuccess: false, isError: true })],
    [
      'could not be refreshed from cached values',
      getResult({ data: details('x'), isSuccess: false, isError: true }),
    ],
    [
      'came back without its policy',
      getResult({ data: { Results: { ...details('x').Results, Policy: undefined } } }),
    ],
    [
      'came back without its rule',
      getResult({ data: { Results: { ...details('x').Results, Rule: undefined } } }),
    ],
  ])('cannot be submitted while the policy %s', (_, result) => {
    serve(() => result)
    renderPage()
    expect(screen.queryByRole('button', { name: 'Submit' })).not.toBeInTheDocument()
    expect(screen.queryByRole('switch')).not.toBeInTheDocument()
    expect(screen.queryAllByText(/Could not load this policy/)).toHaveLength(
      result.isFetching ? 0 : 1
    )
  })

  it('asks for the whole name when it holds &, # or +', () => {
    router.query = { PolicyName: 'R&D #1 + test', RuleName: 'R&D #1 + test_Rule' }
    let requested
    serve((url) => {
      requested = Object.fromEntries(new URL(url, 'http://localhost').searchParams)
      return noData
    })
    renderPage()
    expect(requested).toEqual({ ...router.query, tenantFilter: 'contoso.com' })
  })

  it('loads the policy again on every visit and after a save', () => {
    const result = getResult({ data: details('x') })
    serve(() => result)
    renderPage()
    const query = ApiGetCall.mock.calls
      .map(([opts]) => opts)
      .findLast((opts) => opts.url?.startsWith('/api/ListSafeLinksPolicyDetails'))
    expect(query.staleTime).toBe(0)
    expect(ApiPostCall.mock.calls.map(([opts]) => opts.relatedQueryKeys)).toContain(query.queryKey)
  })

  it('saves a policy with a disabled rule without enabling the rule', async () => {
    const result = getResult({ data: details('Contoso policy', { State: 'Disabled' }) })
    serve(() => result)
    renderPage()

    const submit = await screen.findByRole('button', { name: 'Submit' })
    await waitFor(() => expect(submit).toBeEnabled())
    expect(screen.getByRole('switch', { name: 'Enable Rule' })).not.toBeChecked()
    await userEvent.click(submit)

    await waitFor(() => expect(post.mutate).toHaveBeenCalled())
    expect(post.mutate.mock.calls[0][0].data).toMatchObject({
      tenantFilter: 'contoso.com',
      PolicyName: 'Sales',
      RuleName: 'Sales_Rule',
      State: false,
    })
  })
})
