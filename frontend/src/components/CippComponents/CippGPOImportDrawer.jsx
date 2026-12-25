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

export const CippGPOImportDrawer = ({
  requiredPermissions = [],
  PermissionButton = Button,
}) => {
  const [drawerVisible, setDrawerVisible] = useState(false)
  const [dialogApi, setDialogApi] = useState(null)
  const formControl = useForm()
  const actionDialog = useDialog()
  const tenant = useWatch({
    control: formControl.control,
    name: 'tenantFilter',
  })
  const content = useWatch({ control: formControl.control, name: 'content' })
  const analyze = ApiPostCall({ urlFromData: true })
  const result = analyze.isSuccess ? analyze.data?.data?.Results : null

  // The report is uploaded as-is (GPMC writes UTF-16); Intune reads the bytes itself.
  const readReport = (file) => {
    if (!file) return
    const reader = new FileReader()
    reader.onload = () => {
      formControl.setValue('content', String(reader.result).split(',')[1] ?? '')
      formControl.setValue('fileName', file.name)
      analyze.reset()
    }
    reader.readAsDataURL(file)
  }

  const checkReport = () => {
    const { tenantFilter, fileName } = formControl.getValues()
    analyze.mutate({
      url: '/api/ExecGPOImport',
      data: { tenantFilter: tenantFilter?.value, content, fileName },
    })
  }

  const openAction = (api) => {
    setDialogApi(api)
    actionDialog.handleOpen()
  }

  const close = () => {
    setDrawerVisible(false)
    formControl.reset()
    analyze.reset()
  }

  return (
    <>
      <PermissionButton
        {...(PermissionButton === Button ? {} : { requiredPermissions })}
        onClick={() => setDrawerVisible(true)}
        startIcon={<CippIcons.UploadFile />}
      >
        Import from Group Policy
      </PermissionButton>
      <CippOffCanvas
        title="Import from Group Policy"
        visible={drawerVisible}
        onClose={close}
        size="xl"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={analyze} errorsOnly />
            <Stack direction="row" spacing={2}>
              <Button
                variant="contained"
                onClick={checkReport}
                disabled={!tenant?.value || !content || analyze.isPending}
              >
                {analyze.isPending ? 'Checking...' : 'Check report'}
              </Button>
              <Button variant="outlined" onClick={close}>
                Close
              </Button>
            </Stack>
          </Stack>
        }
      >
        <Stack spacing={3}>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            Export a Group Policy object as an XML report, either in Group
            Policy Management (right-click the GPO, Save Report, XML) or with{' '}
            <code>
              Get-GPOReport -Name &apos;GPO name&apos; -ReportType Xml -Path
              gpo.xml
            </code>
            . CIPP checks it against Intune in the tenant you choose and builds
            a settings catalog policy from the settings Intune supports. Nothing
            is saved or deployed until you choose to.
          </Typography>
          <CippFormTenantSelector
            formControl={formControl}
            name="tenantFilter"
            required={true}
            disableClearable={false}
            allTenants={false}
            type="single"
          />
          <CippFormComponent
            type="file"
            name="gpoFile"
            label="Group Policy report (XML)"
            accept=".xml"
            formControl={formControl}
            onChange={readReport}
          />

          {result && (
            <Stack spacing={2}>
              <Box>
                <Typography variant="h6">{result.displayName}</Typography>
                <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                  {result.settingCount} of {result.totalCount} settings can move
                  to Intune.
                </Typography>
              </Box>
              {result.settingCount === 0 ? (
                <Alert severity="warning">
                  None of the settings in this GPO have an Intune equivalent, so
                  there is nothing to save.
                </Alert>
              ) : (
                <Stack direction="row" spacing={2}>
                  <Button
                    variant="contained"
                    startIcon={<CippIcons.Save />}
                    onClick={() =>
                      openAction({
                        type: 'POST',
                        url: '/api/AddIntuneTemplate',
                        data: {
                          RawJSON: 'RawJSON',
                          displayName: 'displayName',
                          description: 'description',
                          TemplateType: '!Catalog',
                        },
                        relatedQueryKeys: templateQueryKeys,
                        confirmText:
                          'Save [displayName] as an Intune template? You can then deploy it to any tenant or add it to a baseline.',
                      })
                    }
                  >
                    Save as template
                  </Button>
                  <Button
                    variant="outlined"
                    startIcon={<CippIcons.RocketLaunch />}
                    onClick={() =>
                      openAction({
                        type: 'POST',
                        url: '/api/AddPolicy',
                        data: {
                          tenantFilter: 'tenantFilter',
                          RAWJson: 'RawJSON',
                          displayName: 'displayName',
                          Description: 'description',
                          TemplateType: '!Catalog',
                          AssignTo: '!on',
                        },
                        confirmText:
                          'Create [displayName] in [tenantFilter]? The policy is created without assignments, so it does not reach any device until you assign it. A policy with the same name is updated.',
                      })
                    }
                  >
                    Import to {result.tenantFilter}
                  </Button>
                </Stack>
              )}
              <Typography variant="subtitle1">
                Settings that move to Intune
              </Typography>
              <CippDataTable
                title="Settings that move to Intune"
                noCard={true}
                data={result.migrated ?? []}
                simpleColumns={[
                  'setting',
                  'category',
                  'scope',
                  'value',
                  'note',
                ]}
              />
              {result.notMigrated?.length > 0 && (
                <>
                  <Typography variant="subtitle1">
                    Settings that stay behind
                  </Typography>
                  <CippDataTable
                    title="Settings that stay behind"
                    noCard={true}
                    data={result.notMigrated}
                    simpleColumns={['setting', 'reason', 'value']}
                  />
                </>
              )}
            </Stack>
          )}
        </Stack>
      </CippOffCanvas>
      {dialogApi && result && (
        <CippApiDialog
          createDialog={actionDialog}
          title="Confirmation"
          api={dialogApi}
          row={result}
        />
      )}
    </>
  )
}
