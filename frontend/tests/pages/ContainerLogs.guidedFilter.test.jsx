import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import { LocalizationProvider } from '@mui/x-date-pickers/LocalizationProvider'
import { AdapterDateFns } from '@mui/x-date-pickers/AdapterDateFns'

// Capture what the page asks ListContainerLogs for; the table itself is not under test.
const tableProps = vi.hoisted(() => ({ current: null }))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return <div>{props.tableFilter}</div>
  },
}))
// One stable object: a new one per render would rebuild the file options forever.
const fileList = vi.hoisted(() => ({
  isSuccess: true,
  isFetching: false,
  data: { Results: [{ Name: 'craft.1.log', SizeFormatted: '25 MB', IsCurrent: false }] },
}))
vi.mock('../../src/api/ApiCall.jsx', async (importOriginal) => ({
  ...(await importOriginal()),
  ApiGetCall: () => fileList,
}))

import Page from '../../src/pages/cipp/advanced/container-management/logs.jsx'

const pick = async (user, field, option) => {
  await user.click(screen.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name: option }))
}

describe('Container logs guided filter', () => {
  beforeEach(() => {
    tableProps.current = null
  })

  it('sends the picked time range, level and file', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Page />)
    await user.click(screen.getByRole('tab', { name: 'Guided Filter' }))
    await pick(user, 'Time Range', 'Last 15 minutes')
    await pick(user, 'Log Level', 'Error')
    await pick(user, 'Log File', 'craft.1.log (25 MB)')
    const before = Date.now()
    await user.click(screen.getByRole('button', { name: 'Search Logs' }))

    await waitFor(() =>
      expect(tableProps.current.apiData).toMatchObject({ Level: 'ERR', File: 'craft.1.log' })
    )
    const minutesBack = (before - Date.parse(tableProps.current.apiData.From)) / 60000
    expect(minutesBack).toBeCloseTo(15, 0)
  }, 30000)

  it('reads a custom range as local time', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <LocalizationProvider dateAdapter={AdapterDateFns}>
        <Page />
      </LocalizationProvider>
    )
    await user.click(screen.getByRole('tab', { name: 'Guided Filter' }))
    await pick(user, 'Time Range', 'Custom Range')

    // A date without a time never reaches the form, so it must not search without that limit.
    const from = screen.getByRole('group', { name: 'From (local time)' })
    await user.click(within(from).getByRole('spinbutton', { name: 'Year' }))
    await user.keyboard('20260701')
    await user.click(screen.getByRole('button', { name: 'Search Logs' }))
    expect((await screen.findAllByText('Enter both a date and a time')).length).toBeGreaterThan(0)
    expect(tableProps.current.apiData).toBeNull()

    for (const [field, digits] of [
      ['From (local time)', '202607011407'],
      ['To (local time)', '202607011422'],
    ]) {
      const group = screen.getByRole('group', { name: field })
      await user.click(within(group).getByRole('spinbutton', { name: 'Year' }))
      await user.keyboard(digits)
    }
    await user.click(screen.getByRole('button', { name: 'Search Logs' }))

    await waitFor(() =>
      expect(tableProps.current.apiData).toMatchObject({
        From: new Date(2026, 6, 1, 14, 7).toISOString(),
        To: new Date(2026, 6, 1, 14, 22).toISOString(),
      })
    )

    // The hidden fields must not block another range.
    await user.click(screen.getByText('Log Query'))
    await user.click(screen.getByRole('button', { name: 'Clear' }))
    await pick(user, 'Time Range', 'Custom Range')
    await pick(user, 'Time Range', 'Last 15 minutes')
    await user.click(screen.getByRole('button', { name: 'Search Logs' }))
    await waitFor(() => expect(tableProps.current.apiData?.From).toBeTruthy())
  }, 30000)
})
