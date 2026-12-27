import { useMemo, useState } from 'react'
import {
  Alert,
  Box,
  Button,
  Chip,
  Stack,
  Tooltip,
  Typography,
} from '@mui/material'
import { alpha } from '@mui/material/styles'
import { useForm, useWatch } from 'react-hook-form'
import { CippIcons } from '../../utils/icon-registry'
import { CippOffCanvas } from './CippOffCanvas'
import { CippFormComponent } from './CippFormComponent'
import { CippFormUserSelector } from './CippFormUserSelector'
import { CippDataTable } from '../CippTable/CippDataTable'
import { ApiGetCall } from '../../api/ApiCall'
import { useSettings } from '../../hooks/use-settings'
import { usePermissions } from '../../hooks/use-permissions'
import { isMultiTenant } from '../../utils/tenant-selection'
import { PermissionButton } from '../../utils/permissions'
import { useAudienceGroups } from '../../hooks/use-audience-groups'

// results[i] is ListUserGroups' array for users[i], or a { Results } failure object.
export const buildGroupComparison = (users, results, referenceId) => {
  const groups = new Map()
  const memberSets = users.map((_, i) => {
    if (!Array.isArray(results?.[i])) return null
    const ids = new Set()
    for (const group of results[i]) {
      ids.add(group.id)
      if (!groups.has(group.id)) groups.set(group.id, group)
    }
    return ids
  })
  const referenceIndex = users.findIndex((user) => user.value === referenceId)
  const referenceSet = memberSets[referenceIndex] ?? null

  const rows = [...groups.values()]
    .sort((a, b) => (a.DisplayName ?? '').localeCompare(b.DisplayName ?? ''))
    .map((group) => {
      const cells = memberSets.map((set, i) => {
        if (!set) return 'error'
        if (set.has(group.id)) return 'member'
        if (!referenceSet) return 'none'
        // every listed group has at least one member among the loaded users
        if (i === referenceIndex) return 'notOnReference'
        return referenceSet.has(group.id) ? 'missing' : 'none'
      })
      const missing = users.filter(
        (_, i) => cells[i] !== 'member' && cells[i] !== 'error'
      )
      // Entra manages these memberships, so they can't be added by hand
      const managed =
        group.GroupTypes?.includes('DynamicMembership') ||
        Boolean(group.OnPremisesSync)
      return {
        group,
        cells,
        missing,
        same: missing.length === 0,
        addable: missing.length > 0 && !managed,
      }
    })

  return { rows, counts: memberSets.map((set) => set?.size ?? null) }
}

const cellText = {
  member: 'Member',
  none: '',
  missing: 'Missing',
  notOnReference: 'Not a member (others are)',
  error: 'Failed to load',
}
const cellState = Object.fromEntries(
  Object.entries(cellText).map(([state, text]) => [text, state])
)

const cellStyles = {
  allMatch: {
    color: 'success',
    icon: CippIcons.Check,
    tip: 'Every user is in this group',
  },
  notOnReference: {
    color: 'warning',
    icon: CippIcons.WarningAmber,
    tip: 'The reference user is not in this group; another user is',
  },
  missing: {
    color: 'error',
    icon: CippIcons.Close,
    tip: 'Not in this group; the reference user is',
  },
}

const styleOf = (row, key) => {
  const state = cellState[row[key]]
  return cellStyles[row.same && state === 'member' ? 'allMatch' : state]
}

const userKey = (user) => user.addedFields?.userPrincipalName ?? user.label

const confirmAdd = (target) => (
  <Stack spacing={1}>
    <Typography variant="body2">
      Add each user to the groups they are not a member of?
    </Typography>
    {(Array.isArray(target) ? target : [target]).map((row) => (
      <Typography variant="body2" key={row.id}>
        <strong>{row.Group}</strong>: {row['Missing Users']}
      </Typography>
    ))}
  </Stack>
)

export const CippCompareUserGroupsDrawer = () => {
  const { currentTenant } = useSettings()
  const { checkPermissions } = usePermissions()
  const canWriteGroups = checkPermissions(['Identity.Group.ReadWrite'])
  const isAllTenants = !currentTenant || isMultiTenant(currentTenant)
  const [visible, setVisible] = useState(false)
  const [compared, setCompared] = useState([])
  const defaultValues = { users: [], reference: null, differencesOnly: true }
  const formControl = useForm({ mode: 'onChange', defaultValues })
  const users = useWatch({ control: formControl.control, name: 'users' }) ?? []
  const reference = useWatch({
    control: formControl.control,
    name: 'reference',
  })
  const differencesOnly = useWatch({
    control: formControl.control,
    name: 'differencesOnly',
  })

  const audienceGroups = useAudienceGroups(currentTenant, {
    enabled: visible && !isAllTenants,
  })

  const memberships = ApiGetCall({
    url: '/api/ListUserGroups',
    queryKey: `ListUserGroups-compare-${currentTenant}-${compared.map((u) => u.value).join(',')}`,
    // Compare is an on-demand check, so it skips the server's response cache
    data: compared.map((user) => ({
      userId: user.value,
      tenantFilter: currentTenant,
      InvalidateCIPPCache: true,
    })),
    bulkRequest: true,
    waiting: compared.length > 1,
  })

  const comparison = useMemo(
    () =>
      memberships.isSuccess
        ? buildGroupComparison(compared, memberships.data, reference?.value)
        : null,
    [memberships.isSuccess, memberships.data, compared, reference?.value]
  )

  const tableData = useMemo(
    () =>
      (comparison?.rows ?? [])
        .filter((row) => !differencesOnly || !row.same)
        .map(({ group, cells, missing, same, addable }) => {
          const audience = audienceGroups.byGroupId.get(
            String(group.id).toLowerCase()
          )?.Audience
          return {
            id: group.id,
            Group: group.DisplayName,
            Type: group.groupType,
            Dynamic: Boolean(group.GroupTypes?.includes('DynamicMembership')),
            'Synced from AD': Boolean(group.OnPremisesSync),
            Audience: audience ?? '',
            'Missing Users': missing
              .map((user) => user.addedFields?.displayName ?? user.label)
              .join(', '),
            missingUserIds: missing.map((user) => user.value),
            same,
            // Audience rules own their group's membership, so a manual add would be undone
            canAdd: addable && audienceGroups.settled && !audience,
            ...Object.fromEntries(
              compared.map((user, i) => [userKey(user), cellText[cells[i]]])
            ),
          }
        }),
    [comparison, differencesOnly, compared, audienceGroups]
  )

  const columns = useMemo(
    () => [
      {
        id: 'Group',
        header: 'Group',
        accessorKey: 'Group',
        size: 320,
        Cell: ({ row: { original } }) => (
          <span>
            {original.Group}
            {original.Dynamic && (
              <Chip label="Dynamic" size="small" sx={{ ml: 1 }} />
            )}
            {original['Synced from AD'] && (
              <Chip label="Synced from AD" size="small" sx={{ ml: 1 }} />
            )}
            {original.Audience && (
              <Chip
                label={`Audience: ${original.Audience}`}
                size="small"
                color="info"
                sx={{ ml: 1 }}
              />
            )}
          </span>
        ),
      },
      { id: 'Type', header: 'Type', accessorKey: 'Type' },
      ...compared.map((user, i) => {
        const key = userKey(user)
        return {
          id: key,
          header: user.addedFields?.displayName ?? user.label,
          accessorFn: (row) => row[key],
          size: 300,
          muiTableHeadCellProps: { align: 'center' },
          muiTableBodyCellProps: ({ row }) => {
            const style = styleOf(row.original, key)
            return {
              align: 'center',
              sx: style
                ? {
                    bgcolor: (theme) =>
                      alpha(theme.palette[style.color].main, 0.15),
                  }
                : undefined,
            }
          },
          Header: () => (
            <Box sx={{ textAlign: 'center' }}>
              {user.addedFields?.displayName ?? user.label}
              <Typography
                variant="caption"
                color="text.secondary"
                sx={{ display: 'block' }}
              >
                {user.addedFields?.userPrincipalName}
              </Typography>
              <Typography
                variant="caption"
                color="text.secondary"
                sx={{ display: 'block' }}
              >
                {comparison?.counts[i] === null
                  ? 'Failed to load'
                  : `${comparison?.counts[i]} ${comparison?.counts[i] === 1 ? 'group' : 'groups'}`}
              </Typography>
              {user.value === reference?.value && (
                <Chip label="Reference" size="small" color="primary" />
              )}
            </Box>
          ),
          Cell: ({ row: { original } }) => {
            if (original[key] === cellText.error) return '-'
            if (original[key] === cellText.none) return null
            const style = styleOf(original, key)
            const Icon = style?.icon ?? CippIcons.Check
            return (
              <Tooltip title={style?.tip ?? 'Member'}>
                <Icon
                  fontSize="small"
                  color={style?.color ?? 'action'}
                  aria-label={style?.tip ?? 'Member'}
                />
              </Tooltip>
            )
          },
        }
      }),
    ],
    [compared, comparison, reference?.value]
  )

  const actions = [
    {
      label: 'Add Missing Members',
      type: 'POST',
      url: '/api/ExecGroupMembers',
      icon: <CippIcons.GroupAdd />,
      data: { action: '!addMember', groupId: 'id', users: 'missingUserIds' },
      multiPost: false,
      bulkFilterEligible: true,
      condition: (row) => canWriteGroups && row.canAdd,
      relatedQueryKeys: ['ListUserGroups-compare-*'],
      confirmText: confirmAdd,
    },
  ]

  const handleClose = () => {
    setVisible(false)
    setCompared([])
    formControl.reset(defaultValues)
  }

  return (
    <>
      <PermissionButton
        requiredPermissions={['Identity.User.Read']}
        onClick={() => setVisible(true)}
        startIcon={<CippIcons.Compare />}
      >
        Compare Users&apos; Groups
      </PermissionButton>
      <CippOffCanvas
        title="Compare Users' Groups"
        visible={visible}
        onClose={handleClose}
        size="xxl"
        footer={
          <Stack direction="row" spacing={1}>
            <Button
              variant="contained"
              onClick={() => setCompared(users)}
              disabled={
                isAllTenants || users.length < 2 || memberships.isFetching
              }
            >
              Compare
            </Button>
            <Button variant="outlined" onClick={handleClose}>
              Close
            </Button>
          </Stack>
        }
      >
        <Stack spacing={2} sx={{ my: 2 }}>
          {isAllTenants && (
            <Alert severity="warning">
              Comparing group memberships works within one tenant. Select a
              specific tenant using the tenant selector first.
            </Alert>
          )}
          <Typography variant="body2" color="text.secondary">
            Pick two or more users to see which groups they are directly a
            member of. Choose a reference user to mark in red the groups another
            user is missing compared with the reference, and in yellow the
            groups the reference user is missing that someone else is in.
          </Typography>
          <CippFormUserSelector
            formControl={formControl}
            name="users"
            label="Users to compare"
            multiple={true}
            disabled={isAllTenants}
            addedField={{
              displayName: 'displayName',
              userPrincipalName: 'userPrincipalName',
            }}
          />
          <Stack
            direction={{ xs: 'column', md: 'row' }}
            spacing={2}
            sx={{ alignItems: 'center' }}
          >
            <Box sx={{ flex: 1, width: '100%' }}>
              <CippFormComponent
                type="autoComplete"
                name="reference"
                label="Reference user (optional)"
                formControl={formControl}
                multiple={false}
                creatable={false}
                options={users}
              />
            </Box>
            <CippFormComponent
              type="switch"
              name="differencesOnly"
              label="Differences only"
              formControl={formControl}
            />
          </Stack>

          {comparison &&
            !memberships.isFetching &&
            compared.map(
              (user, i) =>
                comparison.counts[i] === null && (
                  <Alert severity="error" key={user.value}>
                    Could not load the groups of {user.label}:{' '}
                    {memberships.data?.[i]?.Results?.[0]?.resultText ??
                      'unknown error'}
                  </Alert>
                )
            )}

          {compared.length > 1 && (
            <CippDataTable
              noCard={true}
              title={`Group comparison - ${currentTenant}`}
              queryKey={`CompareUserGroups-${currentTenant}-${reference?.value ?? 'none'}`}
              data={tableData}
              columns={columns}
              actions={actions}
              isFetching={memberships.isFetching}
              refreshFunction={memberships}
              maxHeightOffset="480px"
            />
          )}
        </Stack>
      </CippOffCanvas>
    </>
  )
}
