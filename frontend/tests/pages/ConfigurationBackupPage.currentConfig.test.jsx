import React, { useState } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fireEvent, screen } from '@testing-library/react'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
import { api, getResult } from '../mocks/api-call'

vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
const drawerOnSuccess = vi.hoisted(() => [])
vi.mock('../../src/components/CippComponents/CippBackupScheduleDrawer', () => ({
  CippBackupScheduleDrawer: ({ buttonText, onSuccess }) => {
    drawerOnSuccess.push(onSuccess)
    return <button>{buttonText}</button>
  },
}))
vi.mock('../../src/components/CippComponents/CippRestoreBackupDrawer', () => ({
  CippRestoreBackupDrawer: () => null,
}))
vi.mock('../../src/components/CippComponents/CippFormTenantSelector', () => ({
  CippFormTenantSelector: () => null,
}))
// the remove dialog posts api.data.ID to RemoveScheduledItem
const removeDialogApi = vi.hoisted(() => ({ current: null }))
vi.mock('../../src/components/CippComponents/CippApiDialog', () => ({
  CippApiDialog: ({ api: dialogApi }) => {
    removeDialogApi.current = dialogApi
    return null
  },
}))

import Page from '../../src/pages/tenant/manage/configuration-backup.jsx'

// ListScheduledItems rows: Tenant is reshaped to {label, value, type}; a task with no tenant
// comes back as the string 'None'
const task = (rowKey, tenant, name) => ({
  RowKey: rowKey,
  Name: name,
  Tenant: tenant === 'None' ? 'None' : { label: tenant, value: tenant, type: 'Tenant' },
  Command: { value: 'New-CIPPBackup' },
  Parameters: { ScheduledBackupValues: { users: true } },
  Recurrence: { value: '1d' },
  TaskState: 'Planned',
})

const backups = getResult({ data: [] })
let scheduled
api.get = (opts) => (opts?.url === '/api/ListScheduledItems' ? scheduled : backups)

describe('Configuration backup page - current schedule selection', () => {
  beforeEach(() => {
    router.query = {}
    removeDialogApi.current = null
    drawerOnSuccess.length = 0
  })

  it("shows and removes the tenant's own schedule even when the AllTenants schedule is listed first", () => {
    scheduled = getResult({
      data: [
        task('none-row', 'None', 'Orphaned backup'),
        task('all-row', 'AllTenants', 'All tenants backup'),
        task('tenant-row', 'testdomain.com', 'Tenant backup'),
      ],
    })
    renderWithProviders(<Page />)

    expect(screen.getByText('Tenant backup')).toBeInTheDocument()
    expect(screen.queryByText('All tenants backup')).not.toBeInTheDocument()
    expect(removeDialogApi.current.data).toEqual({ ID: 'tenant-row' })
    expect(removeDialogApi.current.confirmText).toContain('testdomain.com')
  })

  it('shows an inherited AllTenants schedule without a way to remove it from the tenant', () => {
    scheduled = getResult({
      data: [task('other-row', 'other.com', 'Other backup'), task('all-row', 'AllTenants', 'All tenants backup')],
    })
    renderWithProviders(<Page />)

    expect(screen.getByText('All tenants backup')).toBeInTheDocument()
    expect(screen.getByText(/other tenants use too/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Remove Backup Schedule' })).not.toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Add Backup Schedule' })).toBeInTheDocument()
    expect(removeDialogApi.current.data.ID).toBeUndefined()
  })

  it('still removes the AllTenants schedule when All Tenants is selected', () => {
    scheduled = getResult({ data: [task('all-row', 'AllTenants', 'All tenants backup')] })
    renderWithProviders(<Page />, { settings: settingsWith({ currentTenant: 'AllTenants' }) })

    expect(screen.getByRole('button', { name: 'Remove Backup Schedule' })).toBeInTheDocument()
    expect(screen.queryByText(/other tenants use too/)).not.toBeInTheDocument()
    expect(removeDialogApi.current.data).toEqual({ ID: 'all-row' })
    expect(removeDialogApi.current.confirmText).toContain('All Tenants')
  })

  it('offers no removal of the AllTenants schedule to a user who cannot remove it', () => {
    scheduled = getResult({ data: [task(undefined, 'AllTenants', 'All tenants backup')] })
    renderWithProviders(<Page />, { settings: settingsWith({ currentTenant: 'AllTenants' }) })

    expect(screen.getByText('All tenants backup')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Remove Backup Schedule' })).not.toBeInTheDocument()
  })

  it('is a tenant page: with a tenant group selected its layout must not run it as All Tenants', () => {
    expect(Page.getLayout(<div />).props.usesTenant).not.toBe(false)
  })

  it('does not hand the add drawer a new onSuccess per render, which refetches the schedules forever', () => {
    scheduled = getResult({ data: [task('all-row', 'AllTenants', 'All tenants backup')] })
    const Host = () => {
      const [, setCount] = useState(0)
      return (
        <>
          <button onClick={() => setCount((count) => count + 1)}>rerender</button>
          <Page />
        </>
      )
    }
    renderWithProviders(<Host />)
    const rendersBefore = drawerOnSuccess.length
    fireEvent.click(screen.getByRole('button', { name: 'rerender' }))

    expect(drawerOnSuccess.length).toBeGreaterThan(rendersBefore)
    expect(new Set(drawerOnSuccess).size).toBe(1)
  })
})
