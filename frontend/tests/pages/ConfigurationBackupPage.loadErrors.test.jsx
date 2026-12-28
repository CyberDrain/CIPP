import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fireEvent, screen } from '@testing-library/react'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { api, getResult } from '../mocks/api-call'

vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippBackupScheduleDrawer', () => ({
  CippBackupScheduleDrawer: ({ buttonText }) => <button>{buttonText}</button>,
}))
vi.mock('../../src/components/CippComponents/CippRestoreBackupDrawer', () => ({
  CippRestoreBackupDrawer: () => null,
}))
vi.mock('../../src/components/CippComponents/CippApiDialog', () => ({
  CippApiDialog: () => null,
}))

import Page from '../../src/pages/tenant/manage/configuration-backup.jsx'

const failed = (message) =>
  getResult({
    isSuccess: false,
    isError: true,
    error: {
      response: { status: 403, data: message },
      message: 'Request failed',
    },
  })

let scheduled
let backups
api.get = (opts) =>
  opts?.url === '/api/ListScheduledItems' ? scheduled : backups

describe('Configuration backup page - load errors and empty states', () => {
  beforeEach(() => {
    router.query = {}
    scheduled = getResult({ data: [] })
    backups = getResult({ data: [] })
  })

  it('shows a failed schedule load as an error, not as a tenant without a schedule', () => {
    scheduled = failed('no scheduler access')
    renderWithProviders(<Page />)

    expect(screen.getByText(/no scheduler access/)).toBeInTheDocument()
    expect(
      screen.queryByText('No Backup Configuration')
    ).not.toBeInTheDocument()
    expect(
      screen.queryByRole('button', { name: 'Add Backup Schedule' })
    ).not.toBeInTheDocument()

    fireEvent.click(screen.getByRole('button', { name: 'Retry' }))
    expect(scheduled.refetch).toHaveBeenCalledTimes(1)
  })

  it('does not offer to add a schedule while it is still unknown whether there is one', () => {
    scheduled = getResult({ isSuccess: false, isFetching: true })
    renderWithProviders(<Page />)

    expect(
      screen.queryByRole('button', { name: 'Add Backup Schedule' })
    ).not.toBeInTheDocument()
  })

  it('shows a failed history load as an error, not as a tenant without backups', () => {
    backups = failed('no backup access')
    renderWithProviders(<Page />)

    expect(screen.getByText(/no backup access/)).toBeInTheDocument()
    expect(screen.queryByText('No Backup History')).not.toBeInTheDocument()
    // the schedule loaded fine, so its own card still works
    expect(
      screen.getByRole('button', { name: 'Add Backup Schedule' })
    ).toBeInTheDocument()

    fireEvent.click(screen.getByRole('button', { name: 'Retry' }))
    expect(backups.refetch).toHaveBeenCalledTimes(1)
  })

  it('does not tell a single tenant that a new schedule will cover all tenants', () => {
    renderWithProviders(<Page />)

    const emptyState = screen
      .getByText('No Backup Configuration')
      .closest('[role="alert"]')
    expect(emptyState).toHaveTextContent('testdomain.com')
    expect(emptyState).not.toHaveTextContent(/all tenants/i)
  })

  it('does not tell a user limited to certain tenants to select All Tenants', () => {
    scheduled = getResult({
      data: [
        {
          RowKey: 'all-row',
          Name: 'All tenants backup',
          Tenant: { label: 'AllTenants', value: 'AllTenants', type: 'Tenant' },
          Parameters: { ScheduledBackupValues: { users: true } },
          TaskState: 'Planned',
        },
      ],
    })
    renderWithProviders(<Page />)

    const notice = screen.getByText(/other tenants use too/)
    expect(notice).toHaveTextContent(
      'Only a user with access to all tenants can remove it'
    )
    expect(notice).not.toHaveTextContent(/select all tenants to remove/i)
  })
})
