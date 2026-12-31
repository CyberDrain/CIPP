import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippIcons } from '../../../utils/icon-registry'
import { HeaderedTabbedLayout } from '../../../layouts/HeaderedTabbedLayout'
import { useForm, useFormState, useWatch } from 'react-hook-form'
import { ApiGetCall, ApiPostCall } from '../../../api/ApiCall'
import { useEffect, useRef, useState } from 'react'
import isEqual from 'lodash/isEqual'
import { useRouter } from 'next/router'
import CippFormComponent from '../../../components/CippComponents/CippFormComponent'
import {
  Stack,
  Box,
  Typography,
  Button,
  Card,
  CardContent,
  Tooltip,
  SvgIcon,
  IconButton,
  Alert,
} from '@mui/material'
import { Grid } from '@mui/system'
import { CippPropertyListCard } from '../../../components/CippCards/CippPropertyListCard'
import CippButtonCard from '../../../components/CippCards/CippButtonCard'
import { getCippFormatting } from '../../../utils/get-cipp-formatting'
import CippCustomVariables from '../../../components/CippComponents/CippCustomVariables'
import { CippOffboardingDefaultSettings } from '../../../components/CippComponents/CippOffboardingDefaultSettings'
import { CippApiResults } from '../../../components/CippComponents/CippApiResults'
import { useSettings } from '../../../hooks/use-settings'
import { CippDataTable } from '../../../components/CippTable/CippDataTable'
import tabOptions from './tabOptions.json'
import { CippHead } from '../../../components/CippComponents/CippHead'
import { isMultiTenant } from '../../../utils/tenant-selection'

// The Out of Office editor reports an empty message as '<p></p>'
const isAllOff = (value) =>
  value && typeof value === 'object'
    ? Object.values(value).every(isAllOff)
    : !value || value === '<p></p>'

// Parts of a form that hold several separate fields
const FIELD_SETS = ['offboardingDefaults', 'vacationDefaults', 'postExecution']

// The Out of Office editor rewrites the stored HTML when it loads, so compare its text only
const isSameValue = (key, a, b) => {
  const text = (html) => String(html ?? '').split(/<[^>]*>|\s+/).join('')
  return key === 'OOO' ? text(a) === text(b) : isEqual(a, b) || (isAllOff(a) && isAllOff(b))
}

// What is on screen, with the server values that are new in the fields without unsaved input
const keepUnsaved = (current, loaded, server) =>
  Object.fromEntries(
    Object.keys({ ...server, ...current }).map((key) => {
      const [now, before, next] = [current?.[key], loaded?.[key], server?.[key]]
      if (FIELD_SETS.includes(key)) return [key, keepUnsaved(now, before, next)]
      const isNew = !isEqual(next, before) && isSameValue(key, now, before)
      return [key, isNew ? next : now]
    })
  )

const hasGroup = (groups, { Id }) => groups.some((g) => g.Id === Id)

const Page = () => {
  const router = useRouter()
  const { templateId } = router.query
  const settings = useSettings()
  // Prioritize URL query parameter, then fall back to settings
  const currentTenant = router.query.tenantFilter || settings.currentTenant

  const formControl = useForm({
    mode: 'onChange',
  })

  const offboardingFormControl = useForm({
    mode: 'onChange',
  })

  const [offboardingReset, setOffboardingReset] = useState(false)
  const offboardingValues = useWatch({
    control: offboardingFormControl.control,
    name: 'offboardingDefaults',
  })
  const clearOffboardingDefaults = offboardingReset && isAllOff(offboardingValues)

  const [groupTableData, setGroupTableData] = useState([])

  // What each card last loaded or saved, to tell unsaved input from server values
  const loaded = useRef({})
  const markSaved = (card, values) => {
    if (loaded.current.tenant === currentTenant) loaded.current[card] = values
  }

  const allGroups = ApiGetCall({
    url: '/api/ListTenantGroups?MembershipPicker=true',
    queryKey: 'TenantGroupMembershipPicker',
  })

  // The API decides which groups this user may change; these only explain its answer
  const groupMembership = (group) =>
    group?.GroupType === 'dynamic'
      ? 'Set by the group rules'
      : group?.MembershipLocked
        ? 'Locked: scopes a custom role'
        : 'Can be changed here'
  const hasLockedGroups = (allGroups.data?.Results || []).some((g) => g.MembershipLocked)

  const handleAddGroup = () => {
    const selected = formControl.getValues('selectedGroup')
    if (!selected || selected.fixed) return
    if (groupTableData.find((g) => g.Id === selected.value)) return
    const full = (allGroups.data?.Results || []).find((g) => g.Id === selected.value)
    setGroupTableData([
      ...groupTableData,
      {
        Id: selected.value,
        Name: selected.label,
        Description: full?.Description || '',
        GroupType: 'static',
        Membership: groupMembership(full),
      },
    ])
    formControl.setValue('selectedGroup', null)
  }

  const handleRemoveGroup = (row) => {
    const toRemove = Array.isArray(row) ? row : [row]
    const removeIds = toRemove.map((r) => r.Id)
    setGroupTableData((prev) => prev.filter((g) => !removeIds.includes(g.Id)))
  }

  // API call for updating tenant properties
  const updateTenant = ApiPostCall({
    relatedQueryKeys: [
      `TenantProperties_${currentTenant}`,
      'ListTenants-notAllTenants',
      'TenantSelector',
    ],
  })

  // API call for updating offboarding defaults
  const updateOffboardingDefaults = ApiPostCall({
    relatedQueryKeys: [
      `TenantProperties_${currentTenant}`,
      'CustomVariables*',
      'ListTenants-Form*',
    ],
  })

  const vacationFormControl = useForm({ mode: 'onChange' })
  const updateVacationDefaults = ApiPostCall({
    relatedQueryKeys: [`TenantProperties_${currentTenant}`, 'ListTenants-notAllTenants'],
  })

  const { isValid: isFormValid } = useFormState({ control: formControl.control })
  const { isValid: isOffboardingFormValid } = useFormState({
    control: offboardingFormControl.control,
  })

  const tenantDetails = ApiGetCall({
    url:
      currentTenant && !isMultiTenant(currentTenant)
        ? `/api/ListTenantDetails?tenantFilter=${currentTenant}`
        : null,
    queryKey:
      currentTenant && !isMultiTenant(currentTenant) ? `TenantProperties_${currentTenant}` : null,
  })

  // Covers returning from a tenant that failed to load; a normal switch is caught by isNewTenant below.
  useEffect(() => {
    loaded.current = {}
  }, [currentTenant])

  useEffect(() => {
    if (tenantDetails.isSuccess && tenantDetails.data && !isMultiTenant(currentTenant)) {
      const isNewTenant = loaded.current.tenant !== currentTenant
      if (isNewTenant) loaded.current = { tenant: currentTenant, groups: [] }
      const load = (form, card, server) => {
        form.reset(
          isNewTenant ? server : keepUnsaved(form.getValues(), loaded.current[card], server),
          { keepErrors: !isNewTenant }
        )
        loaded.current[card] = server
      }

      load(formControl, 'properties', {
        customerId: currentTenant,
        Alias: tenantDetails?.data?.customProperties?.Alias ?? '',
      })

      // Build group table from current memberships, cross-referencing full group data for GroupType
      const currentGroups = tenantDetails.data.Groups || []
      const allGroupsData = allGroups.data?.Results || []
      const serverGroups = currentGroups.map((g) => {
        const full = allGroupsData.find((ag) => ag.Id === g.Id)
        return {
          Id: g.Id,
          Name: g.Name,
          Description: full?.Description || '',
          GroupType: full?.GroupType || 'static',
          MembershipLocked: full?.MembershipLocked === true,
          Membership: groupMembership(full ?? g),
        }
      })
      // Groups added or removed here but not saved yet stay that way
      const loadedGroups = loaded.current.groups
      setGroupTableData((prev) => {
        const shown = isNewTenant ? [] : prev
        return [
          ...serverGroups.filter((g) => hasGroup(shown, g) || !hasGroup(loadedGroups, g)),
          ...shown.filter((g) => !hasGroup(loadedGroups, g) && !hasGroup(serverGroups, g)),
        ]
      })
      loaded.current.groups = serverGroups

      // Set up offboarding defaults with default values
      const tenantOffboardingDefaults = tenantDetails.data?.customProperties?.OffboardingDefaults
      const defaultOffboardingValues = {
        ConvertToShared: false,
        RemoveGroups: false,
        RemoveGroupOwnership: false,
        RemoveRoles: false,
        RemoveManager: false,
        HideFromGAL: false,
        RemoveLicenses: false,
        removeCalendarInvites: false,
        RevokeSessions: false,
        removePermissions: false,
        RemoveRules: false,
        ResetPass: false,
        KeepCopy: false,
        DeleteUser: false,
        RemoveMobile: false,
        WipeMobile: false,
        DisableSignIn: false,
        RemoveMFADevices: false,
        RemoveTeamsPhoneDID: false,
        ClearImmutableId: false,
        DisableOneDriveSharing: false,
        removeCalendarPermissions: false,
        OOO: '',
      }

      let offboardingDefaults = {}

      if (tenantOffboardingDefaults) {
        try {
          const parsed = JSON.parse(tenantOffboardingDefaults)
          offboardingDefaults = {
            offboardingDefaults: { ...defaultOffboardingValues, ...parsed },
          }
        } catch {
          offboardingDefaults = { offboardingDefaults: defaultOffboardingValues }
        }
      } else {
        offboardingDefaults = { offboardingDefaults: defaultOffboardingValues }
      }

      load(offboardingFormControl, 'offboarding', offboardingDefaults)
      if (isNewTenant) setOffboardingReset(false)

      let storedVacation = {}
      try {
        storedVacation = JSON.parse(tenantDetails.data?.customProperties?.VacationDefaults) || {}
      } catch {
        storedVacation = {}
      }
      load(vacationFormControl, 'vacation', {
        vacationDefaults: {
          PolicyId: [],
          createTravelPolicy: false,
          addUsageLocation: false,
          excludeLocationAuditAlerts: false,
          ...storedVacation,
        },
      })
    }
  }, [tenantDetails.isSuccess, tenantDetails.data, allGroups.data, currentTenant])

  const handleResetOffboardingDefaults = () => {
    const defaultOffboardingValues = {
      ConvertToShared: false,
      RemoveGroups: false,
      RemoveGroupOwnership: false,
      RemoveRoles: false,
      RemoveManager: false,
      HideFromGAL: false,
      RemoveLicenses: false,
      removeCalendarInvites: false,
      RevokeSessions: false,
      removePermissions: false,
      RemoveRules: false,
      ResetPass: false,
      KeepCopy: false,
      DeleteUser: false,
      RemoveMobile: false,
      WipeMobile: false,
      DisableSignIn: false,
      RemoveMFADevices: false,
      RemoveTeamsPhoneDID: false,
      ClearImmutableId: false,
      DisableOneDriveSharing: false,
      removeCalendarPermissions: false,
      OOO: '',
    }

    offboardingFormControl.reset({ offboardingDefaults: defaultOffboardingValues })
    setOffboardingReset(true)
  }

  let offboardingSource = null
  if (tenantDetails.isSuccess) {
    offboardingSource = tenantDetails.data?.customProperties?.OffboardingDefaults ? 'tenant' : 'user'
  }

  const title = 'Manage Tenant'

  // Show message for AllTenants
  if (isMultiTenant(currentTenant)) {
    return (
      <HeaderedTabbedLayout
        tabOptions={tabOptions}
        title={title}
        actions={[]}
        actionsData={{}}
        isFetching={false}
      >
        <CippHead title="Edit Tenant" />
        <Box sx={{ py: 4 }}>
          <Card>
            <CardContent>
              <Box sx={{ textAlign: 'center', py: 4 }}>
                <CippIcons.Business sx={{ fontSize: 64, color: 'text.secondary', mb: 2 }} />
                <Typography variant="h5" gutterBottom>
                  Select a Specific Tenant
                </Typography>
                <Typography variant="body1" sx={{
                  color: "text.secondary"
                }}>
                  Tenant editing is not available when "All Tenants" is selected. Please select a
                  specific tenant to edit its configuration.
                </Typography>
              </Box>
            </CardContent>
          </Card>
        </Box>
      </HeaderedTabbedLayout>
    );
  }

  return (
    <HeaderedTabbedLayout
      tabOptions={tabOptions}
      title={title}
      actions={[]}
      actionsData={{}}
      isFetching={tenantDetails.isFetching}
    >
      <CippHead title="Edit Tenant" />
      <Box sx={{ p: 1 }}>
        <Grid container spacing={3}>
          {/* First Row - Tenant Details and Edit Form */}
          <Grid size={{ md: 4, xs: 12 }}>
            <CippPropertyListCard
              title="Tenant Details"
              actionButton={
                <Tooltip title="Refresh">
                  <span>
                    <IconButton
                      onClick={() => tenantDetails.refetch()}
                      disabled={tenantDetails.isFetching}
                      size="small"
                      sx={{ mt: 0.25 }}
                    >
                      <SvgIcon fontSize="small">
                        <CippIcons.Sync />
                      </SvgIcon>
                    </IconButton>
                  </span>
                </Tooltip>
              }
              propertyItems={[
                { label: 'Display Name', value: tenantDetails.data?.displayName },
                {
                  label: 'Tenant ID',
                  value: getCippFormatting(tenantDetails.data?.id, 'Tenant'),
                },
                {
                  label: 'Default Domain',
                  value: currentTenant,
                },
                {
                  label: 'Created',
                  value: getCippFormatting(tenantDetails.data?.createdDateTime, 'datetime'),
                },
                {
                  label: 'Address',
                  value:
                    [
                      tenantDetails.data?.street,
                      tenantDetails.data?.city,
                      tenantDetails.data?.state,
                      tenantDetails.data?.postalCode,
                      tenantDetails.data?.countryLetterCode,
                    ]
                      .filter(Boolean)
                      .join(', ') || undefined,
                },
                { label: 'Business Phone', value: tenantDetails.data?.businessPhones },
                {
                  label: 'Technical Contact',
                  value: tenantDetails.data?.technicalNotificationMails,
                },
                {
                  label: 'On-Premises Sync',
                  value: tenantDetails.data?.onPremisesSyncEnabled
                    ? getCippFormatting(tenantDetails.data?.onPremisesLastSyncDateTime, 'datetime')
                    : 'Disabled',
                },
              ].filter(
                (item) => item.value !== undefined && item.value !== null && item.value !== ''
              )}
              showDivider={false}
              isFetching={tenantDetails.isFetching}
            />
          </Grid>

          <Grid size={{ md: 8, xs: 12 }}>
            <CippButtonCard
              title="Edit Tenant Properties"
              CardButton={
                <Button
                  variant="contained"
                  color="primary"
                  startIcon={<CippIcons.Save />}
                  onClick={() => formControl.handleSubmit((values) => {
                    const formattedValues = {
                      tenantAlias: values.Alias,
                      tenantGroups: groupTableData.map((g) => ({
                        groupId: g.Id,
                        groupName: g.Name,
                      })),
                      customerId: tenantDetails.data?.id,
                    }
                    updateTenant.mutate(
                      { url: '/api/EditTenant', data: formattedValues },
                      {
                        onSuccess: () => {
                          markSaved('properties', { Alias: values.Alias })
                          markSaved('groups', groupTableData)
                        },
                      }
                    )
                  })()}
                  disabled={updateTenant.isPending || !isFormValid || tenantDetails.isFetching}
                >
                  {updateTenant.isPending ? 'Saving...' : 'Save Changes'}
                </Button>
              }
              isFetching={tenantDetails.isFetching}
            >
              <Stack spacing={2}>
                <CippFormComponent
                  type="textField"
                  name="Alias"
                  label="Tenant Alias"
                  placeholder="Enter a custom alias for this tenant to be displayed in CIPP."
                  formControl={formControl}
                  isFetching={tenantDetails.isFetching}
                  disabled={tenantDetails.isFetching}
                />
                <Box>
                  <Typography variant="subtitle1" sx={{ mb: 2 }}>
                    Tenant Groups
                  </Typography>
                  {hasLockedGroups && (
                    <Alert severity="info" sx={{ mb: 2 }}>
                      Groups used to scope a custom role can only be changed by an administrator.
                      You can add this tenant to any other static group, or remove it, here.
                    </Alert>
                  )}
                  <Stack direction="row" spacing={1} sx={{ mb: 2, alignItems: 'flex-end' }}>
                    <Box sx={{ flex: 1 }}>
                      <CippFormComponent
                        type="autoComplete"
                        name="selectedGroup"
                        label="Add Group"
                        formControl={formControl}
                        multiple={false}
                        creatable={false}
                        options={(
                          allGroups.data?.Results?.filter(
                            (g) => !groupTableData.find((t) => t.Id === g.Id)
                          ) || []
                        ).map((g) => {
                          const fixed = g.GroupType === 'dynamic' || g.MembershipLocked === true
                          return {
                            label: g.Name,
                            value: g.Id,
                            fixed,
                            ...(fixed && { description: groupMembership(g) }),
                          }
                        })}
                        getOptionDisabled={(option) => option.fixed === true}
                        isFetching={allGroups.isFetching}
                        disabled={tenantDetails.isFetching}
                      />
                    </Box>
                    <Tooltip title="Add Group">
                      <span>
                        <Button
                          variant="contained"
                          onClick={handleAddGroup}
                          disabled={tenantDetails.isFetching}
                          sx={{ mb: 0.5 }}
                        >
                          <SvgIcon fontSize="small">
                            <CippIcons.PlusIcon />
                          </SvgIcon>
                        </Button>
                      </span>
                    </Tooltip>
                  </Stack>
                  <CippDataTable
                    noCard={true}
                    data={groupTableData}
                    simple={false}
                    simpleColumns={['Name', 'Description', 'GroupType', 'Membership']}
                    isFetching={allGroups.isFetching || tenantDetails.isFetching}
                    actions={[
                      {
                        label: 'Remove',
                        icon: <CippIcons.Delete />,
                        confirmText: 'Remove this tenant from [Name]?',
                        customFunction: handleRemoveGroup,
                        condition: (row) => row.GroupType !== 'dynamic' && !row.MembershipLocked,
                      },
                    ]}
                  />
                </Box>
                <CippApiResults apiObject={updateTenant} />
              </Stack>
            </CippButtonCard>
          </Grid>

          <Grid size={{ md: 12, xs: 12 }}>
            <Card>
              <CardContent sx={{ pb: 0 }}>
                <Typography variant="h6">Custom Variables</Typography>
              </CardContent>
              <CippCustomVariables id={currentTenant} />
            </Card>
          </Grid>

          {/* Second Row - Offboarding Defaults beside Vacation Defaults */}
          <Grid size={{ md: 6, xs: 12 }}>
            <CippButtonCard
              title="Tenant Offboarding Defaults"
              CardButton={
                <Button
                  variant="contained"
                  color="primary"
                  startIcon={<CippIcons.Save />}
                  onClick={() => offboardingFormControl.handleSubmit((values) => {
                    const offboardingSettings = values.offboardingDefaults || values
                    const formattedValues = {
                      customerId: tenantDetails.data?.id || currentTenant,
                      defaultDomainName: tenantDetails.data?.defaultDomainName || currentTenant,
                      offboardingDefaults: clearOffboardingDefaults ? null : offboardingSettings,
                    }
                    updateOffboardingDefaults.mutate(
                      { url: '/api/EditTenantOffboardingDefaults', data: formattedValues },
                      {
                        onSuccess: () => {
                          markSaved('offboarding', values)
                          setOffboardingReset(false)
                        },
                      }
                    )
                  })()}
                  disabled={
                    updateOffboardingDefaults.isPending ||
                    !isOffboardingFormValid ||
                    tenantDetails.isFetching
                  }
                >
                  {updateOffboardingDefaults.isPending ? 'Saving...' : 'Save Changes'}
                </Button>
              }
              isFetching={tenantDetails.isFetching}
            >
              <Stack spacing={2}>
                <Typography variant="body2" sx={{
                  color: "text.secondary"
                }}>
                  Configure default offboarding settings specifically for this tenant. These
                  settings will override user defaults when offboarding users in this tenant.
                </Typography>

                {clearOffboardingDefaults ? (
                  <Alert severity="warning">
                    Select Save Changes to remove this tenant's own defaults and use the user
                    defaults instead.
                  </Alert>
                ) : offboardingSource === 'tenant' ? (
                  <Alert severity="info">
                    This tenant has its own defaults, used instead of the user defaults. An option
                    that is off here starts off, even if it is on in the user defaults.
                  </Alert>
                ) : offboardingSource === 'user' ? (
                  <Alert severity="info">
                    This tenant has no defaults of its own, so offboarding starts from the user
                    defaults and the switches below are not used. Saving gives this tenant its own
                    defaults, and every option left off will start off.
                  </Alert>
                ) : null}

                <CippOffboardingDefaultSettings
                  defaultsSource={offboardingSource}
                  formControl={offboardingFormControl}
                  title="Tenant Offboarding Defaults"
                  tenantFilter={currentTenant}
                />

                <Box>
                  <Button
                    variant="outlined"
                    onClick={handleResetOffboardingDefaults}
                    disabled={updateOffboardingDefaults.isPending || tenantDetails.isFetching}
                    sx={{ mr: 2 }}
                  >
                    Reset All to Off
                  </Button>
                  <Typography
                    variant="body2"
                    sx={{
                      color: "text.secondary",
                      mt: 1
                    }}>
                    Click "Reset All to Off" to turn off all options, then click "Save" to clear
                    tenant defaults.
                  </Typography>
                </Box>

                <CippApiResults apiObject={updateOffboardingDefaults} />
              </Stack>
            </CippButtonCard>
          </Grid>

          <Grid size={{ md: 6, xs: 12 }}>
            <Stack spacing={3}>
              <CippButtonCard
                title="Tenant Vacation Defaults"
                CardButton={
                  <Button
                    variant="contained"
                    color="primary"
                    startIcon={<CippIcons.Save />}
                    onClick={() => vacationFormControl.handleSubmit((values) => {
                      updateVacationDefaults.mutate({
                        url: '/api/EditTenantVacationDefaults',
                        data: {
                          customerId: tenantDetails.data?.id || currentTenant,
                          defaultDomainName: tenantDetails.data?.defaultDomainName || currentTenant,
                          vacationDefaults: {
                          ...values.vacationDefaults,
                          // Store only what the wizard needs, not the full policy objects
                          PolicyId: (values.vacationDefaults?.PolicyId || []).map((policy) => ({
                            value: policy.value,
                            label: policy.label,
                          })),
                        },
                        },
                      }, { onSuccess: () => markSaved('vacation', values) })
                    })()}
                    disabled={updateVacationDefaults.isPending || tenantDetails.isFetching}
                  >
                    {updateVacationDefaults.isPending ? 'Saving...' : 'Save Changes'}
                  </Button>
                }
                isFetching={tenantDetails.isFetching}
              >
                <Stack spacing={2}>
                  <Typography variant="body2" sx={{
                    color: "text.secondary"
                  }}>
                    Defaults the Vacation Mode wizard pre-fills for this tenant. They can be changed
                    per vacation.
                  </Typography>
                  <CippFormComponent
                    type="autoComplete"
                    label="Conditional Access policies to exempt"
                    name="vacationDefaults.PolicyId"
                    api={{
                      queryKey: `ListConditionalAccessPolicies-${currentTenant}`,
                      url: '/api/ListGraphRequest',
                      data: {
                        tenantFilter: currentTenant,
                        Endpoint: 'conditionalAccess/policies',
                        AsApp: true,
                      },
                      dataKey: 'Results',
                      labelField: (option) => `${option.displayName}`,
                      valueField: 'id',
                      showRefresh: true,
                    }}
                    multiple={true}
                    formControl={vacationFormControl}
                  />
                  <CippFormComponent
                    type="switch"
                    name="vacationDefaults.createTravelPolicy"
                    label="Create temporary travel policy by default"
                    formControl={vacationFormControl}
                  />
                  <CippFormComponent
                    type="switch"
                    name="vacationDefaults.addUsageLocation"
                    label="Add users' usage location to the travel destinations"
                    formControl={vacationFormControl}
                  />
                  <CippFormComponent
                    type="switch"
                    name="vacationDefaults.excludeLocationAuditAlerts"
                    label="Exclude users from location-based alerts by default"
                    formControl={vacationFormControl}
                  />
                  <CippApiResults apiObject={updateVacationDefaults} />
                </Stack>
              </CippButtonCard>
            </Stack>
          </Grid>
        </Grid>
      </Box>
    </HeaderedTabbedLayout>
  );
}

Page.getLayout = (page) => <DashboardLayout usesTenant={false}>{page}</DashboardLayout>

export default Page
