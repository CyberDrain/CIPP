import { useState } from 'react'
import PropTypes from 'prop-types'
import { Alert, Box, Skeleton, Stack, Typography } from '@mui/material'
import { ApiGetCall } from '../../api/ApiCall'
import { CippDataTable } from '../CippTable/CippDataTable'
import { getCippError } from '../../utils/get-cipp-error'
import { CippIcons } from '../../utils/icon-registry'

const CLASSIC_TYPE = 'Microsoft.Management.Services.Api.DeviceConfiguration'
const CATALOG_TYPE = 'DeviceManagementConfigurationPolicy'
// The API keeps an answer for ten minutes, so a refresh has to ask for a new one, under a new key
const LIVE = { InvalidateCIPPCache: true }

/**
 * The exact answer for one device of a failing policy: the settings failing on it and every other
 * policy in conflict there, whatever its type. Loads when the device row opens.
 */
export const CippIntunePolicyDeviceCheck = ({ row, device, tenant }) => {
  const policyId = row?.id
  const deviceId = device?.IntuneDeviceId
  const userId = device?.UserId
  const [refreshes, setRefreshes] = useState(0)
  const refresh = () => setRefreshes((count) => count + 1)
  const check = ApiGetCall({
    url: '/api/ListIntunePolicyFailures',
    data: {
      tenantFilter: tenant,
      policyId,
      policyBaseTypeName: row?.PolicyBaseTypeName,
      detail: 'device',
      deviceId,
      userId,
      ...(refreshes > 0 && LIVE),
    },
    queryKey: `IntunePolicyFailures-${tenant}-${policyId}-device-${deviceId}-${userId}-${refreshes}`,
    waiting: Boolean(policyId && tenant && deviceId && userId),
  })

  if (check.isFetching && !check.isSuccess) {
    return (
      <Box sx={{ p: 2 }}>
        <Skeleton variant="rounded" height={160} />
      </Box>
    )
  }

  if (check.isError) {
    return (
      <Box sx={{ p: 2 }}>
        <Alert severity="error">
          {getCippError(check.error) || 'Unable to check this device.'}
        </Alert>
      </Box>
    )
  }

  const results = check.data?.Results ?? {}
  const isCatalog = row?.PolicyBaseTypeName === CATALOG_TYPE
  const inConflict = device?.ReportStatus === 'Conflict'
  // conflictingPolicies is null when it could not be worked out, which is not the same as none
  const settings = (results.settings ?? []).map((setting) => ({
    id: setting.settingName,
    settingName: setting.settingName,
    SettingStatus: setting.status,
    ErrorCode: setting.errorCode,
    conflictingPolicies: !Array.isArray(setting.conflictingPolicies)
      ? ''
      : setting.conflictingPolicies.length > 0
        ? setting.conflictingPolicies.map((policy) => policy.name).join(', ')
        : setting.status === 'Conflict'
          ? 'None found'
          : '',
  }))
  const policies = (results.policies ?? []).map((policy) => ({
    id: policy.id,
    PolicyName: policy.name,
    // Intune names the type without spaces here: SettingsCatalog
    PolicyType: String(policy.type ?? '').replace(/([a-z])([A-Z])/g, '$1 $2'),
    PolicyState: policy.deleted ? 'Deleted' : 'Active',
    SetsSettingInConflict:
      policy.setsFailingSetting === true
        ? 'Yes'
        : policy.setsFailingSetting === false
          ? 'No'
          : 'Unknown',
  }))

  return (
    <Stack spacing={2}>
      {Object.values(results.errors ?? {}).map((message) => (
        <Alert key={message} severity="warning">
          {message}
        </Alert>
      ))}
      {results.settings && (
        <>
          <Typography variant="subtitle1">Failing settings on this device</Typography>
          {settings.length === 0 ? (
            <Alert severity="info">
              Intune reports no failing setting for this policy on this device.
              {!isCatalog && ' It does not report settings for every type of policy.'}
            </Alert>
          ) : (
            <CippDataTable
              noCard
              title="Failing settings on this device"
              data={settings}
              simpleColumns={['settingName', 'SettingStatus', 'conflictingPolicies', 'ErrorCode']}
              isFetching={check.isFetching}
              refreshFunction={refresh}
            />
          )}
        </>
      )}
      {inConflict && results.policies && (
        <>
          <Typography variant="subtitle1">Other policies in conflict on this device</Typography>
          {policies.length === 0 ? (
            <Alert severity="info">No other policy is in conflict on this device.</Alert>
          ) : (
            <CippDataTable
              noCard
              title="Other policies in conflict on this device"
              data={policies}
              simpleColumns={
                isCatalog
                  ? ['PolicyName', 'SetsSettingInConflict', 'PolicyState', 'PolicyType']
                  : ['PolicyName', 'PolicyState', 'PolicyType']
              }
              isFetching={check.isFetching}
              refreshFunction={refresh}
            />
          )}
        </>
      )}
    </Stack>
  )
}

CippIntunePolicyDeviceCheck.propTypes = {
  row: PropTypes.object,
  device: PropTypes.object,
  tenant: PropTypes.string,
}

/**
 * Drill-down for one failing Intune configuration policy: its failing settings (with the other
 * policies involved in a conflict) and the devices in Error or Conflict. Loads when the row opens,
 * in three steps so the tables do not wait on the slower lookups: the devices and settings, then
 * the conflicting policies, then deleted policies on the devices no conflicting policy explains.
 * A device row opens the exact check for that one device.
 */
export const CippIntunePolicyFailureDetails = ({ row, tenant }) => {
  const policyId = row?.id
  const policyType = row?.PolicyBaseTypeName
  const [refreshes, setRefreshes] = useState(0)
  const query = {
    tenantFilter: tenant,
    policyId,
    policyBaseTypeName: policyType,
    ...(refreshes > 0 && LIVE),
  }
  const queryKey = `IntunePolicyFailures-${tenant}-${policyId}-${refreshes}`
  const request = ApiGetCall({
    url: '/api/ListIntunePolicyFailures',
    data: query,
    queryKey,
    waiting: Boolean(policyId && tenant),
  })

  const results = request.data?.Results ?? {}
  const hasConflicts = (results.devices ?? []).some((device) => device.ReportStatus === 'Conflict')
  // Conflicting policies can only be looked up for these two policy types
  const canPair = policyType === CLASSIC_TYPE || policyType === CATALOG_TYPE
  // Each later step is keyed on the load it was derived from and waits for it to settle, so a
  // reload of an earlier step starts the later ones again instead of leaving their answer on screen
  const conflictsWanted = Boolean(
    request.isSuccess && !request.isFetching && hasConflicts && canPair
  )
  const conflicts = ApiGetCall({
    url: '/api/ListIntunePolicyFailures',
    data: { ...query, detail: 'conflicts' },
    queryKey: `${queryKey}-conflicts-${request.dataUpdatedAt}`,
    waiting: conflictsWanted,
    retry: 1,
  })
  const conflictsReady = conflictsWanted && conflicts.isSuccess && !conflicts.isFetching
  const pairing = (conflictsReady && conflicts.data?.Results) || {}
  const partnerIds = (pairing.partnerIds ?? []).join(',')
  const deletedWanted = conflictsReady && pairing.unexplainedDevices > 0
  const deleted = ApiGetCall({
    url: '/api/ListIntunePolicyFailures',
    data: { ...query, detail: 'deletedPolicies', partnerIds },
    queryKey: `${queryKey}-deleted-${partnerIds}-${conflicts.dataUpdatedAt}`,
    waiting: deletedWanted,
    retry: 1,
  })
  const deletedReady = deletedWanted && deleted.isSuccess && !deleted.isFetching

  if (request.isFetching && !request.isSuccess) {
    return (
      <Box sx={{ p: 2 }}>
        <Skeleton variant="rounded" height={160} />
      </Box>
    )
  }

  if (request.isError) {
    return (
      <Box sx={{ p: 2 }}>
        <Alert severity="error">
          {getCippError(request.error) || 'Unable to load the policy failure details.'}
        </Alert>
      </Box>
    )
  }

  const conflictsFailed = conflictsWanted && conflicts.isError && !conflicts.isFetching
  const pairingPending = hasConflicts && canPair && !conflictsReady && !conflictsFailed
  const paired = pairing.settings ?? []
  const describePartners = (settingName, conflictDevices) => {
    if (!hasConflicts || !canPair) return ''
    if (conflictsFailed) return 'Lookup failed'
    if (pairingPending) return 'Looking up...'
    const partners =
      paired.find((setting) => setting.settingName === settingName)?.conflictingPolicies ?? []
    if (partners.length === 0) return conflictDevices > 0 ? 'None found' : ''
    // the count is for the whole policy, not this setting; a device row gives the per-setting answer
    return partners
      .map((partner) =>
        partner.devices
          ? `${partner.name} (also in conflict on ${partner.devices} of ${pairing.conflictDevices} devices)`
          : partner.name
      )
      .join(', ')
  }
  const reported = results.settings ?? []
  // Intune can count a conflict on the other policy's side only, so the lookup can add settings
  const settings = [
    ...reported,
    ...paired.filter(
      (setting) => !reported.some((known) => known.settingName === setting.settingName)
    ),
  ].map((setting) => ({
    ...setting,
    id: setting.settingName,
    conflictingPolicies: describePartners(setting.settingName, setting.conflictDevices),
  }))
  const unexplained = pairing.unexplainedDevices ?? 0
  // The report repeats a device per user, so the user is part of the row's identity
  const devices = (results.devices ?? []).map((device) => ({
    ...device,
    id: `${device.IntuneDeviceId}-${device.UserId}`,
  }))
  const errors = Object.values(results.errors ?? {})
  const deletedPolicies = (deletedReady && deleted.data?.Results?.deletedPolicies) || []
  // every step's key carries the count, so all three start again
  const refresh = () => setRefreshes((count) => count + 1)

  const deviceActions = [
    {
      label: 'View Device',
      link: '/endpoint/MEM/devices/device?deviceId=[IntuneDeviceId]',
      color: 'info',
      icon: <CippIcons.EyeIcon />,
      multiPost: false,
    },
    {
      label: 'View in Intune',
      link: `https://intune.microsoft.com/${tenant}/#view/Microsoft_Intune_Devices/DeviceSettingsMenuBlade/~/overview/mdmDeviceId/[IntuneDeviceId]`,
      color: 'info',
      icon: <CippIcons.EyeIcon />,
      target: '_blank',
      multiPost: false,
      external: true,
    },
  ]

  return (
    <Stack spacing={2}>
      {errors.map((message) => (
        <Alert key={message} severity="warning">
          {message}
        </Alert>
      ))}
      {pairingPending && (
        <Alert severity="info">
          Looking up the policies in conflict with this one. This usually takes under a minute.
        </Alert>
      )}
      {conflictsFailed && (
        <Alert severity="error">
          {getCippError(conflicts.error) || 'Unable to look up the conflicting policies.'} No
          conflicting policies are shown, because the list would be incomplete. Refresh the table
          to try again, or select a device below to check that device alone.
        </Alert>
      )}
      {unexplained > 0 && (
        <Alert severity="info">
          {unexplained} of {pairing.conflictDevices} devices in conflict could not be matched to
          another settings catalog policy. The conflict on them can come from a profile of another
          type, or from a deleted policy. Select a device below to see every policy in conflict on
          it.
        </Alert>
      )}
      {deletedWanted && deleted.isFetching && (
        <Alert severity="info">
          Checking the devices no other policy explains for policies that have been deleted. This
          can take a few minutes.
        </Alert>
      )}
      {deletedWanted && deleted.isError && !deleted.isFetching && (
        <Alert severity="warning">
          {getCippError(deleted.error) || 'Unable to check the devices for deleted policies.'}{' '}
          Refresh the table to try again.
        </Alert>
      )}
      {deletedPolicies.length > 0 && (
        <Alert severity="info">
          These devices still report policies that have been deleted: {deletedPolicies.join(', ')}.
          A conflict with no conflicting policy listed can come from one of them.
        </Alert>
      )}
      {/* noCard drops the card header, so the section titles sit above each table */}
      <Typography variant="subtitle1">Failing Settings</Typography>
      <CippDataTable
        noCard
        title="Failing Settings"
        data={settings}
        simpleColumns={['settingName', 'errorDevices', 'conflictDevices', 'conflictingPolicies']}
        isFetching={request.isFetching}
        refreshFunction={refresh}
      />
      <Typography variant="subtitle1">Devices</Typography>
      <CippDataTable
        noCard
        title="Devices"
        data={devices}
        simpleColumns={['DeviceName', 'UPN', 'ReportStatus', 'PspdpuLastModifiedTimeUtc']}
        actions={deviceActions}
        offCanvas={{
          size: 'xl',
          actions: deviceActions,
          children: (device) => (
            <CippIntunePolicyDeviceCheck row={row} device={device} tenant={tenant} />
          ),
        }}
        offCanvasOnRowClick={true}
        isFetching={request.isFetching}
        refreshFunction={refresh}
      />
    </Stack>
  )
}

CippIntunePolicyFailureDetails.propTypes = {
  row: PropTypes.object,
  tenant: PropTypes.string,
}

export default CippIntunePolicyFailureDetails
