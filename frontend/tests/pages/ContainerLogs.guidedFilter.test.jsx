import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'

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
})
