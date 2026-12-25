import { describe, expect, it } from 'vitest'
import { getCloudPcActions } from '../../../src/components/CippComponents/CippCloudPcActions'

const byLabel = (label, tenantFilter = 'contoso.onmicrosoft.com') =>
  getCloudPcActions({ tenantFilter }).find((action) => action.label === label)

describe('getCloudPcActions', () => {
  it('offers no action on a row that is only a tenant error message', () => {
    for (const action of getCloudPcActions({ tenantFilter: 'AllTenants' })) {
      expect(
        action.condition({
          Tenant: 'contoso.onmicrosoft.com',
          CippStatus: 'Access is denied',
        })
      ).toBe(false)
    }
  })

  it('offers End Grace Period only for a Cloud PC in its grace period', () => {
    const action = byLabel('End Grace Period')
    expect(action.condition({ id: 'cpc-1', status: 'inGracePeriod' })).toBe(
      true
    )
    expect(action.condition({ id: 'cpc-1', status: 'provisioned' })).toBe(false)
  })

  it('links to the Intune device only when the Cloud PC has one, taking the tenant from the row in a multi-tenant view', () => {
    expect(byLabel('View Device').condition({ managedDeviceId: 'd-1' })).toBe(
      true
    )
    expect(byLabel('View Device').condition({ managedDeviceId: null })).toBe(
      false
    )
    expect(byLabel('View Device', 'AllTenants').link).toContain(
      'tenantFilter=[Tenant]'
    )
  })

  it('lists the restore points of the Cloud PC being restored, ready ones only', () => {
    const [picker] = byLabel('Restore').fields({ id: 'cpc-1' })
    expect(picker.api.data.Endpoint).toBe(
      'deviceManagement/virtualEndpoint/cloudPCs/cpc-1/retrieveSnapshots()'
    )
    expect(picker.api.queryKey).toBe('CloudPCSnapshots-cpc-1')
    const options = [
      {
        addedFields: { status: 'ready' },
        rawData: { createdDateTime: '2026-12-20T08:00:00Z' },
      },
      {
        addedFields: { status: 'notReady' },
        rawData: { createdDateTime: '2026-12-24T08:00:00Z' },
      },
      {
        addedFields: { status: 'ready' },
        rawData: { createdDateTime: '2026-12-25T05:28:00Z' },
      },
    ]
    expect(picker.api.dataFilter(options)).toEqual([options[2], options[0]])
  })

  it('posts every action to ExecCloudPCAction with the Cloud PC id and refreshes the Cloud PC lists', () => {
    const posts = getCloudPcActions({
      tenantFilter: 'contoso.onmicrosoft.com',
    }).filter((action) => !action.link)
    for (const action of posts) {
      expect(action.url).toBe('/api/ExecCloudPCAction')
      expect(action.data.ID).toBe('id')
      expect(action.relatedQueryKeys).toEqual(['CloudPC*'])
    }
  })
})
