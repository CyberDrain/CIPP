import React from 'react'
import { it, expect, vi, beforeEach } from 'vitest'
import { act, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import Drawer from '../../../src/components/CippComponents/CippTenantAllowBlockListDeployDrawer'
import { templates } from './CippTenantAllowBlockListDeployDrawer.fixtures'

const state = vi.hoisted(() => ({ mutate: vi.fn(), refetch: vi.fn() }))
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: () => state.query,
  ApiPostCall: () => ({ mutate: state.mutate }),
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ children, footer }) => (
    <>
      {children}
      {footer}
    </>
  ),
}))
vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ formControl, options }) => {
    state.form = formControl
    state.options = options
    return null
  },
}))
vi.mock(
  '../../../src/components/CippComponents/CippFormTenantSelector',
  () => ({ CippFormTenantSelector: () => null })
)
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))

const tenants = [{ value: 'testdomain.com', label: 'Test tenant' }]
const button = (name) => screen.getByRole('button', { name })
const click = (name) => fireEvent.click(button(name))
beforeEach(() => {
  vi.clearAllMocks()
  state.query = { data: templates, isSuccess: true, refetch: state.refetch }
})

async function setup() {
  let refresh
  function Harness() {
    const [, rerender] = React.useReducer((n) => n + 1, 0)
    refresh = rerender
    return <Drawer drawerVisible />
  }
  renderWithProviders(<Harness />)
  await act(async () => {
    state.form.setValue('templates', state.options)
    state.form.setValue('tenantID', tenants, { shouldValidate: true })
  })
  await waitFor(() => expect(button('Deploy')).toBeEnabled())
  return (changes) => {
    state.query = { ...state.query, ...changes }
    act(() => refresh())
  }
}

it('folds repeats within and across templates without merging a sender with a URL', async () => {
  await setup()
  expect(screen.getAllByRole('listitem')).toHaveLength(12)
  expect(screen.getAllByText('alpha.example')).toHaveLength(2)
  const shared = within(screen.getByText('shared.example').closest('li'))
  expect(shared.getByText(/Sender blocks.*Never expires/)).toBeVisible()
  expect(shared.getByText(/Extra blocks.*Expires after 30 days/)).toBeVisible()
  expect(shared.queryByText(/conflict/)).toBeNull()
})

it('flags only opposing actions and identifies each conflicting source', async () => {
  await setup()
  expect(screen.getAllByText('Allow / Block conflict')).toHaveLength(3)
  const review = within(screen.getByText('review.example').closest('li'))
  expect(review.getByText(/Partner allows.*Allow.*45 days/)).toBeVisible()
  expect(review.getByText(/Extra blocks.*Block/)).toBeVisible()
  expect(review.getByText(/Sender blocks.*Block/)).toBeVisible()
})

it('keeps the original entries and expiry flags in one request per template', async () => {
  await setup()
  click('Deploy')
  await waitFor(() =>
    expect(state.mutate).toHaveBeenCalledWith({
      url: '/api/AddTenantAllowBlockList',
      bulkRequest: true,
      data: templates.map(
        ({
          entries,
          listMethod,
          listType,
          notes,
          NoExpiration,
          RemoveAfter,
        }) => ({
          entries,
          listMethod,
          listType,
          notes,
          NoExpiration,
          RemoveAfter,
          tenantID: tenants,
        })
      ),
    })
  )
})

it('preserves expanded panels and selection across refresh and uses updated entries', async () => {
  const update = await setup()
  click('By template')
  click('Expand all')
  click('Refresh templates')
  expect(state.refetch).toHaveBeenCalledOnce()
  update({ isFetching: true })
  expect(button('Deploy')).toBeDisabled()
  expect(button('Refresh templates')).toBeDisabled()
  update({
    isFetching: false,
    data: templates.map((row, i) =>
      i === 1 ? { ...row, entries: 'updated.example' } : row
    ),
  })
  expect(button('Collapse all')).toBeEnabled()
  expect(screen.getByText('updated.example')).toBeVisible()
  expect(screen.queryByText('fraud.example')).toBeNull()
  expect(button('Deploy')).toBeEnabled()
})

it('names deleted templates and prevents a partial deployment', async () => {
  const update = await setup()
  update({ data: templates.slice(1) })
  expect(
    screen.getByText(/Remove unavailable templates/).textContent
  ).toContain(templates[0].templateName)
  expect(button('Deploy')).toBeDisabled()
})

it('prevents deployment with stale data until a failed refresh recovers', async () => {
  const update = await setup()
  update({ isSuccess: false, isError: true })
  expect(screen.getByText(/Could not load templates/)).toBeVisible()
  expect(button('Deploy')).toBeDisabled()
  update({ isSuccess: true, isError: false })
  expect(button('Deploy')).toBeEnabled()
})

it('counts unique entries and distinguishes empty, multiple and all tenant selections', async () => {
  await setup()
  for (const [values, label] of [
    [[], 'No tenants selected'],
    [[...tenants, { value: 'other.example' }], '2 tenants'],
    [[...tenants, { value: 'AllTenants' }], 'All tenants'],
  ]) {
    act(() => state.form.setValue('tenantID', values))
    expect(
      screen.getByText(/5 templates.*12 unique entries/)
    ).toHaveTextContent(label)
  }
})
