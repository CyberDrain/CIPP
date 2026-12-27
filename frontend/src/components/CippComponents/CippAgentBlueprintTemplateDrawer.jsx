import { useEffect, useMemo, useState } from 'react'
import { Alert, Button, Stack, Typography } from '@mui/material'
import { useForm } from 'react-hook-form'
import { CippIcons } from '../../utils/icon-registry'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import CippAppPermissionBuilder from './CippAppPermissionBuilder'
import { ApiPostCall } from '../../api/ApiCall'

// Microsoft gives every blueprint this one by itself.
const BUILT_IN_PERMISSION = 'AgentIdentity.CreateAsManager'
const toOptions = (values) =>
  (values ?? []).filter(Boolean).map((value) => ({ label: value, value }))

// A blueprint cannot use its own permissions, so only what its agents inherit is captured.
const capturePermissions = (rows = [], inheritable = []) => {
  const permissions = {}
  for (const row of rows) {
    const entry = inheritable.find((item) => item.resourceAppId === row.appId)
    const application = row.type === 'Application'
    const kind = application ? entry?.roleKind : entry?.kind
    const listed = application ? entry?.roleIds : entry?.scopes
    const inherited =
      kind === 'allAllowed' ||
      (kind === 'enumerated' &&
        listed?.includes(application ? row.id : row.name))
    // A user's own consent is not a grant for the whole tenant.
    if (
      !inherited ||
      row.consentType !== 'AllPrincipals' ||
      row.name === BUILT_IN_PERMISSION
    )
      continue
    permissions[row.appId] ??= {
      applicationPermissions: [],
      delegatedPermissions: [],
    }
    permissions[row.appId][
      application ? 'applicationPermissions' : 'delegatedPermissions'
    ].push({ id: row.id, value: row.name })
  }
  return permissions
}

export const toTemplateForm = ({ template, blueprint } = {}) => {
  if (blueprint) {
    const domain = `@${blueprint.Tenant}`.toLowerCase()
    return {
      displayName: blueprint.displayName ?? '',
      description: blueprint.description ?? '',
      // Another tenant has no user in this tenant's domain.
      sponsors: toOptions(
        blueprint.sponsorNames?.map((name) =>
          name?.toLowerCase().endsWith(domain)
            ? `${name.slice(0, -domain.length)}@%defaultdomain%`
            : name
        )
      ),
      permissions: capturePermissions(
        blueprint.permissions ?? [],
        blueprint.inheritablePermissions ?? []
      ),
    }
  }
  return {
    displayName: template?.displayName ?? '',
    description: template?.description ?? '',
    sponsors: toOptions(template?.sponsors),
    permissions: template?.permissions ?? {},
  }
}

// template edits that template; blueprint starts a new one from a deployed blueprint.
export const CippAgentBlueprintTemplateDrawer = ({
  template = null,
  blueprint = null,
  rowAction = false,
  drawerVisible: controlledVisible,
  setDrawerVisible: setControlledVisible,
}) => {
  const [internalVisible, setInternalVisible] = useState(false)
  const visible = controlledVisible ?? internalVisible
  const setVisible = setControlledVisible ?? setInternalVisible

  // Compared by content, so a re-rendered row does not wipe what was typed.
  const initialValues = JSON.stringify(toTemplateForm({ template, blueprint }))
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: JSON.parse(initialValues),
  })
  const submit = ApiPostCall({
    relatedQueryKeys: ['ListAgentBlueprintTemplates*'],
  })

  useEffect(() => {
    if (visible) formControl.reset(JSON.parse(initialValues))
  }, [visible, initialValues, formControl])

  const handleClose = () => {
    setVisible(false)
    submit.reset()
  }
  const { permissions } = useMemo(
    () => JSON.parse(initialValues),
    [initialValues]
  )
  const currentPermissions = useMemo(
    () => ({ Permissions: permissions }),
    [permissions]
  )
  const handleSubmit = ({ Permissions }) =>
    formControl.handleSubmit((values) =>
      submit.mutate({
        url: '/api/AddAgentBlueprintTemplate',
        data: {
          ...(template && { TemplateGUID: template.GUID }),
          displayName: values.displayName,
          description: values.description,
          sponsors: values.sponsors.map((item) => item.value ?? item),
          permissions: Permissions,
        },
      })
    )()

  return (
    <>
      {!rowAction && (
        <Button onClick={() => setVisible(true)} startIcon={<CippIcons.Add />}>
          New Template
        </Button>
      )}
      <CippOffCanvas
        title={
          template
            ? `Edit Agent Blueprint Template: ${template.displayName}`
            : 'New Agent Blueprint Template'
        }
        visible={visible}
        onClose={handleClose}
        size="xl"
      >
        <Stack spacing={2}>
          <Alert severity="info">
            Add the Agent Blueprint Template standard to a baseline to deploy
            this. Secrets are added per tenant.
          </Alert>
          <CippFormComponent
            type="textField"
            name="displayName"
            label="Blueprint name"
            formControl={formControl}
            helperText="Tenants find the blueprint by this name, so it cannot change later."
            disabled={!!template}
            validators={{ required: 'A name is required' }}
          />
          <CippFormComponent
            type="textField"
            name="description"
            label="Description"
            formControl={formControl}
            multiline
            rows={3}
          />
          <CippFormComponent
            type="autoComplete"
            name="sponsors"
            label="Sponsors"
            formControl={formControl}
            multiple
            creatable
            options={[]}
            helperText="Users or groups that exist in every tenant, such as admin@%defaultdomain%."
            validators={{
              validate: (value) =>
                value?.length > 0 || 'Add at least one sponsor',
            }}
          />
          <Typography variant="h6">Permissions agents get</Typography>
          {visible && (
            <CippAppPermissionBuilder
              formControl={formControl}
              currentPermissions={currentPermissions}
              onSubmit={handleSubmit}
              updatePermissions={submit}
              removePermissionConfirm={true}
              appDisplayName={
                template?.displayName ?? blueprint?.displayName ?? 'Blueprint'
              }
            />
          )}
        </Stack>
      </CippOffCanvas>
    </>
  )
}
