import { Alert } from '@mui/material'
import { ApiGetCall } from '../../api/ApiCall'
import { CippTimeAgo } from './CippTimeAgo'

export const CippHybridTenantWarning = ({ tenantFilter, sx }) => {
  const organization = ApiGetCall({
    url: '/api/ListGraphRequest',
    queryKey: `${tenantFilter}-ListGraphRequest-organization`,
    data: { tenantFilter, Endpoint: 'organization' },
    waiting: !!tenantFilter,
  })

  const org = organization.data?.Results?.[0]
  if (org?.onPremisesSyncEnabled !== true) {
    return null
  }

  const lastSync = org.onPremisesLastSyncDateTime

  return (
    <Alert severity="warning" sx={sx}>
      Directory synchronisation (Microsoft Entra Connect / Cloud Sync) is
      enabled for this tenant.
      {lastSync && (
        <>
          {' '}
          Last sync: <CippTimeAgo data={lastSync} />.
        </>
      )}{' '}
      Users in this tenant are normally created in on-premises Active Directory.
      Continuing here will create a cloud-only account.
    </Alert>
  )
}

export default CippHybridTenantWarning
