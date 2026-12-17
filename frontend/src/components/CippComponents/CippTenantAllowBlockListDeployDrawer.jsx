import { useMemo, useState } from 'react'
import { CippIcons } from '../../utils/icon-registry'
import { Alert, Button, Stack } from '@mui/material'
import { Grid } from '@mui/system'
import { useForm, useFormState } from 'react-hook-form'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import { CippApiResults } from './CippApiResults'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { useSettings } from '../../hooks/use-settings'

const defaultValues = { templates: [], tenantID: [] }

// Pass `template` (a template row) with drawerVisible/setDrawerVisible to deploy that one template
// from a table action; without it the drawer renders its own button and a template picker.
export const CippTenantAllowBlockListDeployDrawer = ({
  buttonText = 'Deploy Template',
  requiredPermissions = [],
  PermissionButton = Button,
  template = null,
  drawerVisible: controlledDrawerVisible,
  setDrawerVisible: controlledSetDrawerVisible,
}) => {
  const [internalDrawerVisible, internalSetDrawerVisible] = useState(false)
  const controlled = controlledDrawerVisible !== undefined
  const drawerVisible = controlled
    ? controlledDrawerVisible
    : internalDrawerVisible
  const setDrawerVisible = controlled
    ? controlledSetDrawerVisible
    : internalSetDrawerVisible
  const [deployedNames, setDeployedNames] = useState([])
  const currentTenant = useSettings().currentTenant

  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })

  const templateList = ApiGetCall({
    url: '/api/ListTenantAllowBlockListTemplates',
    queryKey: 'ListTenantAllowBlockListTemplates-deploy',
    waiting: drawerVisible && !template,
  })
  const templateRows = useMemo(
    () => (Array.isArray(templateList.data) ? templateList.data : []),
    [templateList.data]
  )
  const templateOptions = useMemo(
    () =>
      templateRows.map((row) => ({
        label: `${row.templateName} (${row.listType} ${row.listMethod})`,
        value: row.GUID,
      })),
    [templateRows]
  )

  const deploy = ApiPostCall({
    relatedQueryKeys: ['ListTenantAllowBlockList*'],
  })

  // One response per template comes back; prefix each line with the template it belongs to.
  const namedData = useMemo(() => {
    if (!Array.isArray(deploy.data)) return deploy.data
    return deploy.data.map((response, index) => ({
      Results: (Array.isArray(response?.Results)
        ? response.Results
        : [response?.Results]
      ).map((result) => ({
        ...(typeof result === 'object' ? result : {}),
        resultText: `${deployedNames[index]}: ${typeof result === 'string' ? result : result?.resultText}`,
      })),
    }))
  }, [deploy.data, deployedNames])

  const handleSubmit = formControl.handleSubmit((values) => {
    const selected = template
      ? [template]
      : templateRows.filter((row) =>
          values.templates.some((option) => option.value === row.GUID)
        )
    setDeployedNames(selected.map((row) => row.templateName))
    deploy.mutate({
      url: '/api/AddTenantAllowBlockList',
      bulkRequest: true,
      data: selected.map((row) => ({
        tenantID: values.tenantID,
        entries: row.entries,
        listType: row.listType,
        listMethod: row.listMethod,
        notes: row.notes,
        NoExpiration: row.NoExpiration,
        RemoveAfter: row.RemoveAfter,
      })),
    })
  })

  const handleCloseDrawer = () => {
    setDrawerVisible(false)
    formControl.reset(defaultValues)
    deploy.reset()
  }

  return (
    <>
      {!controlled && (
        <PermissionButton
          {...(PermissionButton !== Button ? { requiredPermissions } : {})}
          onClick={() => setDrawerVisible(true)}
          startIcon={<CippIcons.RocketLaunch />}
        >
          {buttonText}
        </PermissionButton>
      )}

      <CippOffCanvas
        title={
          template
            ? `Deploy ${template.templateName}`
            : 'Deploy Tenant Allow/Block List Template'
        }
        visible={drawerVisible}
        onClose={handleCloseDrawer}
        size="md"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={{ ...deploy, data: namedData }} />
            <div
              style={{
                display: 'flex',
                gap: '8px',
                justifyContent: 'flex-start',
              }}
            >
              <Button
                variant="contained"
                color="primary"
                onClick={handleSubmit}
                disabled={deploy.isPending || !isValid}
              >
                {deploy.isPending
                  ? 'Deploying...'
                  : deploy.isSuccess
                    ? 'Deploy Again'
                    : 'Deploy'}
              </Button>
              <Button variant="outlined" onClick={handleCloseDrawer}>
                Close
              </Button>
            </div>
          </Stack>
        }
      >
        <Grid container spacing={2}>
          {!template && (
            <Grid size={{ xs: 12 }}>
              <CippFormComponent
                type="autoComplete"
                label="Select Templates"
                name="templates"
                formControl={formControl}
                multiple={true}
                creatable={false}
                isFetching={templateList.isFetching}
                options={templateOptions}
                validators={{
                  validate: (value) =>
                    value?.length > 0 || 'Select at least one template',
                }}
              />
            </Grid>
          )}
          <Grid size={{ xs: 12 }}>
            <CippFormTenantSelector
              formControl={formControl}
              label="Select Tenants"
              name="tenantID"
              type="multiple"
              preselectedEnabled={currentTenant !== 'AllTenants'}
              allTenants={true}
              validators={{
                validate: (value) =>
                  value?.length > 0 || 'Select at least one tenant',
              }}
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            <Alert severity="info">
              Entries a tenant already has are left as they are. An entry that
              exists with the opposite action is not changed and is reported as
              a warning.
            </Alert>
          </Grid>
        </Grid>
      </CippOffCanvas>
    </>
  )
}

export default CippTenantAllowBlockListDeployDrawer
