import { useState } from 'react'
import { Alert, Box, Button, Stack, Typography } from '@mui/material'
import { useForm, useWatch } from 'react-hook-form'
import { CippIcons } from '../../utils/icon-registry'
import { CippOffCanvas } from './CippOffCanvas'
import { ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from './CippApiResults'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import CippFormComponent from './CippFormComponent'
import { CippApiDialog } from './CippApiDialog'
import { CippDataTable } from '../CippTable/CippDataTable'
import { useDialog } from '../../hooks/use-dialog'

const templateQueryKeys = [
  'ListIntuneTemplates-table',
  'ListIntuneTemplates-autcomplete',
]

export const policyParts = [
  {
    key: 'catalog',
    templateType: '!Catalog',
    heading: 'Settings catalog policy',
    describe: (part) =>
      `${part.settingCount} ${part.settingCount === 1 ? 'setting' : 'settings'}`,
  },
  {
    key: 'custom',
    templateType: '!Device',
    heading: 'Custom profile',
    describe: (part) =>
      `${part.payloadCount} ${part.payloadCount === 1 ? 'payload' : 'payloads'} the settings catalog cannot hold in full, kept exactly as they are in the file.`,
  },
]

// Each part saves and deploys as its own template type. Conversion needs no tenant, so deploying only appears once one is picked.
export const policyActions = (result, part, tenant) => {
  const row = { ...result[part.key], tenantFilter: tenant }
  const actions = [
    {
      key: 'save',
      row,
      api: {
        type: 'POST',
        url: '/api/AddIntuneTemplate',
        data: {
          RawJSON: 'RawJSON',
          displayName: 'displayName',
          description: 'description',
          TemplateType: part.templateType,
        },
        relatedQueryKeys: templateQueryKeys,
        confirmText:
          'Save [displayName] as an Intune template? You can then deploy it to any tenant or add it to a baseline.',
      },
    },
    {
      key: 'import',
      row,
      api: {
        type: 'POST',
        url: '/api/AddPolicy',
        data: {
          tenantFilter: 'tenantFilter',
          RAWJson: 'RawJSON',
          displayName: 'displayName',
          Description: 'description',
          TemplateType: part.templateType,
          AssignTo: '!on',
        },
        confirmText:
          'Create [displayName] in [tenantFilter]? It is created without assignments, so it does not reach any Mac until you assign it. A policy with the same name is updated.',
      },
    },
  ]
  return tenant ? actions : actions.filter((action) => action.key === 'save')
}

export const CippMobileConfigImportDrawer = ({
  requiredPermissions = [],
  PermissionButton = Button,
}) => {
  const [drawerVisible, setDrawerVisible] = useState(false)
  const [dialog, setDialog] = useState(null)
  const formControl = useForm()
  const actionDialog = useDialog()
  const tenant = useWatch({
    control: formControl.control,
    name: 'tenantFilter',
  })
  const content = useWatch({ control: formControl.control, name: 'content' })
  const convert = ApiPostCall({})
  const result = convert.isSuccess ? convert.data?.data?.Results : null
  const movedCount =
    result?.payloads?.filter((payload) => payload.result === 'Settings catalog')
      .length ?? 0

  const readProfile = (file) => {
    if (!file) return
    const reader = new FileReader()
    reader.onload = () => {
      formControl.setValue('content', String(reader.result).split(',')[1] ?? '')
      formControl.setValue('fileName', file.name)
      convert.reset()
    }
    reader.readAsDataURL(file)
  }

  const convertProfile = () => {
    const { fileName } = formControl.getValues()
    convert.mutate({
      url: '/api/ExecMobileConfigImport',
      data: { content, fileName },
    })
  }

  const openAction = (action) => {
    setDialog(action)
    actionDialog.handleOpen()
  }

  const close = () => {
    setDrawerVisible(false)
    formControl.reset()
    convert.reset()
  }

  return (
    <>
      <PermissionButton
        {...(PermissionButton === Button ? {} : { requiredPermissions })}
        onClick={() => setDrawerVisible(true)}
        startIcon={<CippIcons.Apple />}
      >
        Import macOS profile
      </PermissionButton>
      <CippOffCanvas
        title="Import a macOS configuration profile"
        visible={drawerVisible}
        onClose={close}
        size="xl"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={convert} errorsOnly />
            <Stack direction="row" spacing={2}>
              <Button
                variant="contained"
                onClick={convertProfile}
                disabled={!content || convert.isPending}
              >
                {convert.isPending ? 'Converting...' : 'Convert profile'}
              </Button>
              <Button variant="outlined" onClick={close}>
                Close
              </Button>
            </Stack>
          </Stack>
        }
      >
        <Stack spacing={3}>
          <CippFormTenantSelector
            formControl={formControl}
            name="tenantFilter"
            required={false}
            disableClearable={false}
            allTenants={false}
            type="single"
          />
          <CippFormComponent
            type="file"
            name="profileFile"
            label="Configuration profile (.mobileconfig)"
            accept=".mobileconfig,.plist,.xml"
            formControl={formControl}
            onChange={readProfile}
          />

          {result && (
            <Stack spacing={2}>
              <Box>
                <Typography variant="h6">{result.displayName}</Typography>
                <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                  {movedCount} of {result.payloadCount}{' '}
                  {result.payloadCount === 1
                    ? 'payload moves'
                    : 'payloads move'}{' '}
                  to the settings catalog.
                </Typography>
              </Box>
              {!result.catalog && (
                <Alert severity="info">
                  Nothing in this profile fits the settings catalog, so it can
                  only be saved or deployed as a custom profile.
                </Alert>
              )}
              {policyParts
                .filter((part) => result[part.key])
                .map((part) => (
                  <Box key={part.key}>
                    <Typography variant="subtitle1">{part.heading}</Typography>
                    <Typography
                      variant="body2"
                      sx={{ color: 'text.secondary', mb: 1 }}
                    >
                      {result[part.key].displayName}:{' '}
                      {part.describe(result[part.key])}
                    </Typography>
                    <Stack direction="row" spacing={2}>
                      {policyActions(result, part, tenant?.value).map(
                        (action) => (
                          <Button
                            key={action.key}
                            variant={
                              action.key === 'save' ? 'contained' : 'outlined'
                            }
                            startIcon={
                              action.key === 'save' ? (
                                <CippIcons.Save />
                              ) : (
                                <CippIcons.RocketLaunch />
                              )
                            }
                            onClick={() => openAction(action)}
                          >
                            {action.key === 'save'
                              ? 'Save as template'
                              : `Import to ${tenant.value}`}
                          </Button>
                        )
                      )}
                    </Stack>
                  </Box>
                ))}
              <Typography variant="subtitle1">Payloads</Typography>
              <CippDataTable
                title="Payloads"
                noCard={true}
                data={result.payloads ?? []}
                simpleColumns={['payload', 'type', 'result', 'reason']}
              />
              {result.migrated?.length > 0 && (
                <>
                  <Typography variant="subtitle1">
                    Settings that move to the settings catalog
                  </Typography>
                  <CippDataTable
                    title="Settings that move to the settings catalog"
                    noCard={true}
                    data={result.migrated}
                    simpleColumns={['payload', 'setting', 'value', 'note']}
                  />
                </>
              )}
              {result.notMigrated?.length > 0 && (
                <>
                  <Typography variant="subtitle1">
                    Why payloads stay in the custom profile
                  </Typography>
                  <CippDataTable
                    title="Why payloads stay in the custom profile"
                    noCard={true}
                    data={result.notMigrated}
                    simpleColumns={['payload', 'setting', 'reason', 'value']}
                  />
                </>
              )}
            </Stack>
          )}
        </Stack>
      </CippOffCanvas>
      {dialog && result && (
        <CippApiDialog
          createDialog={actionDialog}
          title="Confirmation"
          api={dialog.api}
          row={dialog.row}
        />
      )}
    </>
  )
}
