import { useState } from 'react'
import { Alert, Button, Stack } from '@mui/material'
import { Grid } from '@mui/system'
import { useForm, useFormState, useWatch } from 'react-hook-form'
import { useSettings } from '../../hooks/use-settings'
import { CippIcons } from '../../utils/icon-registry'
import { isMultiTenant } from '../../utils/tenant-selection'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import { CippApiResults } from './CippApiResults'
import { ApiPostCall } from '../../api/ApiCall'

const defaultValues = {
  tenantID: [],
  SpoofedUser: '',
  SendingInfrastructure: '',
  SpoofType: null,
  Action: null,
}

// An IPv4 address with no mask, or a mask other than /24
const IP_WITHOUT_24 = /^\d{1,3}(\.\d{1,3}){3}(\/(?!24$)\d+)?$/

export const CippAddSpoofedSenderDrawer = ({
  requiredPermissions = [],
  PermissionButton = Button,
}) => {
  const { currentTenant } = useSettings()
  const [drawerVisible, setDrawerVisible] = useState(false)
  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })
  const action = useWatch({ control: formControl.control, name: 'Action' })
  const addPair = ApiPostCall({
    relatedQueryKeys: ['ListTenantAllowBlockListSpoofItems*'],
  })

  const handleSubmit = formControl.handleSubmit((values) => {
    addPair.mutate({
      url: '/api/AddTenantAllowBlockListSpoofItem',
      data: {
        tenantID: values.tenantID,
        SpoofedUser: values.SpoofedUser.trim(),
        SendingInfrastructure: values.SendingInfrastructure.trim(),
        SpoofType: values.SpoofType.value,
        Action: values.Action.value,
      },
    })
  })

  const handleClose = () => {
    setDrawerVisible(false)
    formControl.reset(defaultValues)
    addPair.reset()
  }

  return (
    <>
      <PermissionButton
        {...(PermissionButton !== Button ? { requiredPermissions } : {})}
        onClick={() => setDrawerVisible(true)}
        startIcon={<CippIcons.PlaylistAdd />}
      >
        Add Spoofed Sender
      </PermissionButton>

      <CippOffCanvas
        title="Add Spoofed Sender"
        visible={drawerVisible}
        onClose={handleClose}
        size="lg"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={addPair} />
            <Stack direction="row" spacing={1}>
              <Button
                variant="contained"
                onClick={handleSubmit}
                disabled={addPair.isPending || !isValid}
              >
                {addPair.isPending
                  ? 'Adding...'
                  : addPair.isSuccess
                    ? 'Add Another'
                    : 'Add Pair'}
              </Button>
              <Button variant="outlined" onClick={handleClose}>
                Close
              </Button>
            </Stack>
          </Stack>
        }
      >
        <Grid container spacing={2}>
          <Grid size={{ xs: 12 }}>
            <CippFormTenantSelector
              formControl={formControl}
              label="Select Tenants"
              name="tenantID"
              type="multiple"
              preselectedEnabled={!isMultiTenant(currentTenant)}
              allTenants={true}
              validators={{ required: 'At least one tenant must be selected' }}
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            <CippFormComponent
              type="textField"
              label="Spoofed sender"
              name="SpoofedUser"
              formControl={formControl}
              helperText="The domain or address shown in From: a domain for an outside sender, the full address for your own domains, or * for any."
              validators={{
                validate: (value) =>
                  value.trim() !== '' || 'Enter the spoofed sender',
                deps: ['SendingInfrastructure'],
              }}
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            <CippFormComponent
              type="textField"
              label="Sending infrastructure"
              name="SendingInfrastructure"
              formControl={formControl}
              helperText="The sending server's reverse DNS domain, its IP address with /24 if it has none, a verified DKIM domain, or * for any."
              validators={{
                validate: (value, formValues) => {
                  const entry = value.trim()
                  if (entry === '') return 'Enter the sending infrastructure'
                  if (entry === '*' && formValues.SpoofedUser.trim() === '*') {
                    return 'Use * on one side only, not both'
                  }
                  if (IP_WITHOUT_24.test(entry)) {
                    return 'Write an IP address with /24, for example 192.168.100.100/24'
                  }
                  return true
                },
              }}
            />
          </Grid>
          <Grid size={{ xs: 12, md: 6 }}>
            <CippFormComponent
              type="autoComplete"
              label="Spoof type"
              name="SpoofType"
              formControl={formControl}
              multiple={false}
              creatable={false}
              options={[
                { label: 'External (not your domain)', value: 'External' },
                { label: 'Internal (your own domain)', value: 'Internal' },
              ]}
              validators={{ required: 'Choose internal or external' }}
            />
          </Grid>
          <Grid size={{ xs: 12, md: 6 }}>
            <CippFormComponent
              type="autoComplete"
              label="Action"
              name="Action"
              formControl={formControl}
              multiple={false}
              creatable={false}
              options={[
                { label: 'Allow', value: 'Allow' },
                { label: 'Block', value: 'Block' },
              ]}
              validators={{ required: 'Choose allow or block' }}
            />
          </Grid>
          {action?.value === 'Allow' && (
            <Grid size={{ xs: 12 }}>
              <Alert severity="warning">
                An allow pair delivers mail that Microsoft judged to be forged.
              </Alert>
            </Grid>
          )}
          <Grid size={{ xs: 12 }}>
            <Alert severity="info">
              Pairs never expire. If the Spoof Intelligence phishing simulation
              standard or baseline is set to remove extra entries, it deletes an
              allow pair added here unless its sending infrastructure is on its
              list.
            </Alert>
          </Grid>
        </Grid>
      </CippOffCanvas>
    </>
  )
}
