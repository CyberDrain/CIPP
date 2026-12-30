import { afterEach, describe, expect, it, vi } from 'vitest'

vi.mock('../../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({ checkPermissions: () => true }),
}))

import { CippScheduledTaskActions } from '../../../src/components/CippComponents/CippScheduledTaskActions'

const handlers = { openEditDrawer: vi.fn(), openCloneDrawer: vi.fn() }
const run = (label, row) =>
  CippScheduledTaskActions(handlers)
    .find((action) => action.label === label)
    .customFunction(row)

describe('CippScheduledTaskActions', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
    vi.clearAllMocks()
  })

  it('opens an alert on its own page, as the scheduler form would drop its tenants', () => {
    const location = { href: '' }
    vi.stubGlobal('location', location)
    const alert = {
      RowKey: 'a-1',
      Command: 'Get-CIPPAlertMFAAdmins',
      Hidden: true,
    }

    run('Edit Job', alert)
    expect(location.href).toBe(
      '/tenant/administration/alert-configuration/alert?id=a-1'
    )
    run('Clone Job', alert)
    expect(location.href).toBe(
      '/tenant/administration/alert-configuration/alert?id=a-1&clone=true'
    )
    expect(handlers.openEditDrawer).not.toHaveBeenCalled()
    expect(handlers.openCloneDrawer).not.toHaveBeenCalled()
  })

  it('opens other tasks in the drawer, and a visible alert task that the alert page does not list', () => {
    run('Edit Job', {
      RowKey: 't-1',
      Command: 'Get-CIPPMFAState',
      Hidden: true,
    })
    run('Clone Job', {
      RowKey: 't-2',
      Command: 'Get-CIPPAlertMFAAdmins',
      Hidden: false,
    })
    expect(handlers.openEditDrawer).toHaveBeenCalledTimes(1)
    expect(handlers.openCloneDrawer).toHaveBeenCalledTimes(1)
  })
})
