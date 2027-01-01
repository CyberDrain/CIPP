import { fireEvent, screen, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

const tableProps = vi.hoisted(() => ({ current: null }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return props.cardButton
  },
}))
// the tenant picker is stubbed: these tests pin what the page shows and sends
vi.mock('../../src/components/CippComponents/CippFormTenantSelector', () => ({
  CippFormTenantSelector: ({ formControl, name }) => (
    <button
      onClick={() =>
        formControl.setValue(name, [
          { value: 'AllTenants', label: 'All Tenants' },
        ])
      }
    >
      pick all tenants
    </button>
  ),
}))

import Page from '../../src/pages/tools/ioc-lookup'

const open = () => {
  renderWithProviders(<Page />)
  fireEvent.click(screen.getByRole('button', { name: 'New lookup' }))
}
const startButton = () => screen.getByRole('button', { name: 'Start lookup' })
const indicatorBox = () =>
  screen.getByRole('textbox', { name: 'Indicators, one per line' })
const enter = (text) =>
  fireEvent.change(indicatorBox(), {
    target: { value: text },
  })

beforeEach(() => {
  api.get = getResult({ data: [] })
  api.paginated = paginatedResult()
  api.post = postResult()
})
const daysAgo = (days) =>
  new Date(Date.now() - days * 24 * 60 * 60 * 1000).toISOString().slice(0, 10)

describe('IOC Lookup page', () => {
  it('lists lookups and offers to view results, search again and delete', () => {
    renderWithProviders(<Page />)
    expect(tableProps.current.apiUrl).toBe('/api/ListIocLookups')
    expect(tableProps.current.actions.map((action) => action.label)).toEqual([
      'View results',
      'Search again',
      'Delete lookup',
    ])
    expect(tableProps.current.actions[0].link).toBe(
      '/tools/ioc-lookup/results?id=[Id]'
    )
    expect(tableProps.current.simpleColumns).toContain('Outcome')
    expect(tableProps.current.actions[1].data).toEqual({
      Action: '!Rerun',
      Id: 'Id',
    })
    expect(tableProps.current.actions[2].data).toEqual({
      Action: '!Delete',
      Id: 'Id',
    })
  })

  it('starts a lookup with the indicators entered, the tenants and the period', () => {
    open()
    expect(startButton()).toBeDisabled()
    enter('47.74.8.171\n102.206.48.0/22\nPython-urllib/3.6')
    expect(
      screen.getByText('Looking for 1 IP address, 1 IP range, 1 user agent')
    ).toBeVisible()
    expect(startButton()).toBeDisabled()
    fireEvent.click(screen.getByRole('button', { name: 'pick all tenants' }))
    fireEvent.click(startButton())

    expect(api.post.mutate).toHaveBeenCalledWith({
      url: '/api/ExecIocLookup',
      data: {
        Action: 'Start',
        Name: '',
        Indicators: ['47.74.8.171', '102.206.48.0/22', 'Python-urllib/3.6'],
        Tenants: [{ value: 'AllTenants', label: 'All Tenants' }],
        Days: 7,
      },
    })
  })

  it('fills in the name and indicators of a published incident when one is picked', async () => {
    // the incident picker reads the collection page by page; ListIocCollection answers with a list
    api.paginated = paginatedResult([], {
      data: {
        pages: [
          [
            {
              id: 'mspbots-2026-12',
              name: 'MSPbots (December 2026)',
              summary: 'Activity through the MSPbots integration.',
              start: daysAgo(10),
              end: daysAgo(9),
              indicators: ['192.34.22.4', 'AppName: MSPbots'],
            },
          ],
        ],
      },
    })
    open()
    fireEvent.mouseDown(
      screen.getByRole('combobox', { name: 'Start from a published incident' })
    )
    fireEvent.click(await screen.findByText('MSPbots (December 2026)'))

    await waitFor(() =>
      expect(indicatorBox().value).toBe('192.34.22.4\nAppName: MSPbots')
    )
    expect(screen.getByRole('textbox', { name: 'Name' }).value).toBe(
      'MSPbots (December 2026)'
    )
    expect(
      screen.getByText('Looking for 1 IP address, 1 app name')
    ).toBeVisible()
    expect(
      screen.getByText(
        /^Activity through the MSPbots integration\. Reported activity: /
      )
    ).toBeVisible()
    // the search starts at least a day before the reported start
    expect(
      screen.getByRole('combobox', { name: 'How far back to search' }).value
    ).toBe('Last 14 days')

    enter('192.34.22.4\n47.74.8.171')
    fireEvent.change(screen.getByRole('textbox', { name: 'Name' }), {
      target: { value: 'My own name' },
    })
    expect(indicatorBox().value).toBe('192.34.22.4\n47.74.8.171')
    expect(screen.getByRole('textbox', { name: 'Name' }).value).toBe(
      'My own name'
    )
  })

  it('adds the indicators of an imported JSON file to those already entered', async () => {
    open()
    enter('47.74.8.171')
    const file = new File(
      ['{"indicators":["192.34.22.4","47.74.8.171"]}'],
      'iocs.json',
      { type: 'application/json' }
    )
    fireEvent.change(document.querySelector('input[type="file"]'), {
      target: { files: [file] },
    })

    await waitFor(() =>
      expect(screen.getByText('Looking for 2 IP addresses')).toBeVisible()
    )
    expect(indicatorBox().value).toBe('47.74.8.171\n192.34.22.4')
  })

  it('says so when an imported file holds no indicators or is not JSON', async () => {
    open()
    const input = document.querySelector('input[type="file"]')
    fireEvent.change(input, {
      target: { files: [new File(['{"ips":[]}'], 'empty.json')] },
    })
    expect(
      await screen.findByText(/No indicators found in empty.json/)
    ).toBeVisible()
    fireEvent.change(input, {
      target: { files: [new File(['47.74.8.171'], 'list.json')] },
    })
    expect(
      await screen.findByText('list.json is not a valid JSON file.')
    ).toBeVisible()
  })
})
