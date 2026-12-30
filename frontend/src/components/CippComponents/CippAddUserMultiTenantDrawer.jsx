import { useMemo, useState } from 'react'
import { Alert, Button, Stack } from '@mui/material'
import { Grid } from '@mui/system'
import { useForm, useFormState, useWatch } from 'react-hook-form'
import { CippIcons } from '../../utils/icon-registry'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import { CippApiResults } from './CippApiResults'
import { useSettings } from '../../hooks/use-settings'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import countryList from '../../data/countryList.json'

export const CippAddUserMultiTenantDrawer = ({
  buttonText = 'Add User',
  requiredPermissions = [],
  PermissionButton = Button,
}) => {
  const [drawerVisible, setDrawerVisible] = useState(false)
  const settings = useSettings()
  const defaultValues = {
    tenants: [],
    domainType: 'default',
    usageLocation: settings.usageLocation ?? null,
    MustChangePass: true,
  }
  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })
  const selectedTenants = useWatch({
    control: formControl.control,
    name: 'tenants',
  })

  // Cached per-tenant sync status; own key so it does not overwrite the dashboard's wider select.
  const organizationCache = ApiGetCall({
    url: '/api/ListDBCache',
    data: {
      tenantFilter: 'AllTenants',
      type: 'Organization',
      select: 'onPremisesSyncEnabled',
    },
    queryKey: 'AddUserMultiTenant-Organization',
    waiting: drawerVisible,
  })

  const hybridTenantSet = useMemo(() => {
    const rows = Array.isArray(organizationCache.data?.Results)
      ? organizationCache.data.Results
      : []
    return new Set(
      rows
        .filter((row) => row?.onPremisesSyncEnabled === true && row?.Tenant)
        .map((row) => String(row.Tenant).toLowerCase())
    )
  }, [organizationCache.data])

  const selectedHybridTenants = useMemo(
    () =>
      (Array.isArray(selectedTenants) ? selectedTenants : []).filter((t) =>
        hybridTenantSet.has(String(t?.value ?? '').toLowerCase())
      ),
    [selectedTenants, hybridTenantSet]
  )

  const hybridTenantNames = selectedHybridTenants
    .map((t) => t.label || t.value)
    .join(', ')

  const createUsers = ApiPostCall({ relatedQueryKeys: ['Users-*'] })

  const handleSubmit = (values) => {
    const { tenants, domainType, ...user } = values
    // One AddUser call per tenant, so each tenant gets its own generated password back on screen.
    createUsers.mutate({
      url: '/api/AddUser',
      bulkRequest: true,
      data: tenants.map((tenant) => {
        const domain =
          domainType === 'initial'
            ? tenant.addedFields.initialDomainName
            : tenant.addedFields.defaultDomainName
        return {
          ...user,
          tenantFilter: tenant.value,
          PrimDomain: { label: domain, value: domain },
        }
      }),
    })
  }

  const handleClose = (event, reason) => {
    if (reason === 'backdropClick' || reason === 'escapeKeyDown') return
    setDrawerVisible(false)
    formControl.reset(defaultValues)
    createUsers.reset()
  }

  return (
    <>
      <PermissionButton
        {...(PermissionButton !== Button ? { requiredPermissions } : {})}
        onClick={() => setDrawerVisible(true)}
        startIcon={<CippIcons.PersonAdd />}
      >
        {buttonText}
      </PermissionButton>
      <CippOffCanvas
        title="Add User to Multiple Tenants"
        visible={drawerVisible}
        onClose={handleClose}
        size="lg"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={createUsers} />
            <Stack direction="row" spacing={1}>
              <Button
                variant="contained"
                onClick={formControl.handleSubmit(handleSubmit)}
                disabled={!isValid || createUsers.isPending}
              >
                {createUsers.isPending ? 'Creating Users...' : 'Create Users'}
              </Button>
              <Button variant="outlined" onClick={handleClose}>
                Close
              </Button>
            </Stack>
          </Stack>
        }
      >
        <Grid container spacing={2} sx={{ my: 2 }}>
          <Grid size={{ xs: 12 }}>
            <Alert severity="info">
              Creates the same account in every selected tenant, each with its
              own generated password. Licences, groups and roles are not
              assigned here; set them per tenant afterwards.
            </Alert>
          </Grid>
          <Grid size={{ xs: 12 }}>
            <CippFormTenantSelector
              formControl={formControl}
              name="tenants"
              label="Tenants"
            />
          </Grid>
          {selectedHybridTenants.length > 0 && (
            <Grid size={{ xs: 12 }}>
              <Alert severity="warning">
                Directory synchronisation (Microsoft Entra Connect / Cloud Sync)
                is enabled for: {hybridTenantNames}. Users in hybrid tenants are
                normally created in on-premises Active Directory. Continuing
                here will create cloud-only accounts.
              </Alert>
            </Grid>
          )}
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="textField"
              label="First Name"
              name="givenName"
              formControl={formControl}
              fullWidth
            />
          </Grid>
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="textField"
              label="Last Name"
              name="surname"
              formControl={formControl}
              fullWidth
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            <CippFormComponent
              type="textField"
              label="Display Name"
              name="displayName"
              formControl={formControl}
              validators={{ required: 'Display Name is required' }}
              fullWidth
            />
          </Grid>
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="textField"
              label="Username"
              name="username"
              formControl={formControl}
              validators={{
                required: 'Username is required',
                maxLength: {
                  value: 64,
                  message: 'Username cannot exceed 64 characters',
                },
                pattern: {
                  value: /^[A-Za-z0-9'.\-_!#^~]+$/,
                  message:
                    "Username can only contain letters, numbers, and ' . - _ ! # ^ ~ characters",
                },
              }}
              fullWidth
            />
          </Grid>
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="radio"
              label="Domain"
              name="domainType"
              formControl={formControl}
              options={[
                { label: "Each tenant's default domain", value: 'default' },
                { label: '.onmicrosoft.com domain', value: 'initial' },
              ]}
            />
          </Grid>
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="autoComplete"
              label="Usage Location"
              name="usageLocation"
              multiple={false}
              creatable={false}
              options={countryList.map(({ Code, Name }) => ({
                label: Name,
                value: Code,
              }))}
              formControl={formControl}
            />
          </Grid>
          <Grid size={{ xs: 12, sm: 6 }}>
            <CippFormComponent
              type="switch"
              label="Require password change at next logon"
              name="MustChangePass"
              formControl={formControl}
            />
          </Grid>
        </Grid>
      </CippOffCanvas>
    </>
  )
}
