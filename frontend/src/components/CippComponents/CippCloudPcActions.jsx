import { CippIcons } from '../../utils/icon-registry'
import { isMultiTenant } from '../../utils/tenant-selection'

const formatSnapshot = (snapshot) =>
  `${new Date(snapshot.createdDateTime).toLocaleString()} (${snapshot.snapshotType === 'manual' ? 'manual' : 'automatic'})`

// Windows 365 Cloud PC actions, shared by the Cloud PCs list and anywhere a Cloud PC row is shown.
export const getCloudPcActions = ({ tenantFilter } = {}) => {
  // Rows that are only a tenant's error message (multi-tenant views) have no id and get no actions
  const action = (Action, extra) => ({
    type: 'POST',
    url: '/api/ExecCloudPCAction',
    data: { ID: 'id', Name: 'displayName', Action: `!${Action}` },
    relatedQueryKeys: ['CloudPC*'],
    ...extra,
    condition: (row) =>
      Boolean(row?.id) && (extra.condition ? extra.condition(row) : true),
  })
  return [
    {
      label: 'View Device',
      link: isMultiTenant(tenantFilter)
        ? '/endpoint/MEM/devices/device?deviceId=[managedDeviceId]&tenantFilter=[Tenant]'
        : '/endpoint/MEM/devices/device?deviceId=[managedDeviceId]',
      color: 'info',
      icon: <CippIcons.EyeIcon />,
      multiPost: false,
      condition: (row) => Boolean(row.managedDeviceId),
    },
    action('reboot', {
      label: 'Restart',
      icon: <CippIcons.RestartAlt />,
      confirmText:
        'Restart [displayName]? Anyone signed in to it is disconnected while it restarts.',
    }),
    action('troubleshoot', {
      label: 'Check Connection',
      icon: <CippIcons.Healing />,
      confirmText:
        'Run a connection check on [displayName]? Windows 365 tests whether its user can connect, which can briefly disconnect anyone signed in, and shows the result in the Connection column within a few minutes.',
    }),
    action('rename', {
      label: 'Rename',
      icon: <CippIcons.Edit />,
      multiPost: false,
      fields: [
        {
          type: 'textField',
          name: 'displayName',
          label: 'New name',
          validators: {
            required: 'Enter a new name',
            maxLength: { value: 64, message: 'Use 64 characters or fewer' },
          },
        },
      ],
      confirmText:
        'Rename [displayName]? Only the name shown in Windows 365 changes.',
    }),
    action('createSnapshot', {
      label: 'Create Restore Point',
      icon: <CippIcons.Backup />,
      confirmText:
        'Create a restore point of [displayName] now? It appears in the restore point list once Windows 365 has finished.',
    }),
    action('restore', {
      label: 'Restore',
      icon: <CippIcons.Restore />,
      multiPost: false,
      fields: (row) => [
        {
          type: 'autoComplete',
          name: 'snapshot',
          label: 'Restore point',
          multiple: false,
          creatable: false,
          validators: { required: 'Pick a restore point' },
          api: {
            url: '/api/ListGraphRequest',
            data: {
              Endpoint: `deviceManagement/virtualEndpoint/cloudPCs/${row?.id}/retrieveSnapshots()`,
            },
            queryKey: `CloudPCSnapshots-${row?.id}`,
            dataKey: 'Results',
            // Newest first: Windows 365 lists manual restore points after the automatic ones
            dataFilter: (snapshots) =>
              snapshots
                .filter((option) => option.addedFields?.status === 'ready')
                .sort(
                  (a, b) =>
                    new Date(b.rawData.createdDateTime) -
                    new Date(a.rawData.createdDateTime)
                ),
            labelField: formatSnapshot,
            valueField: 'id',
            addedField: { status: 'status' },
            showRefresh: true,
          },
        },
      ],
      confirmText:
        'Restore [displayName] to the restore point you pick? Anything saved on it after that point is lost, and anyone signed in is disconnected while it restores.',
    }),
    action('reprovision', {
      label: 'Reprovision',
      icon: <CippIcons.Refresh />,
      color: 'danger',
      confirmText:
        'Reprovision [displayName]? Windows 365 replaces it with a new Cloud PC from its provisioning policy, and everything on it is deleted, including the user\u2019s files and apps.',
    }),
    action('endGracePeriod', {
      label: 'End Grace Period',
      icon: <CippIcons.Delete />,
      color: 'danger',
      condition: (row) => row.status === 'inGracePeriod',
      confirmText:
        'End the grace period of [displayName]? It is deprovisioned straight away and everything on it is deleted.',
    }),
  ]
}
