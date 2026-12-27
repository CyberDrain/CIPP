import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../auto-label-policies/tabOptions.json'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippApiDialog } from '../../../../components/CippComponents/CippApiDialog.jsx'
import { CippDeployCompliancePolicyDrawer } from '../../../../components/CippComponents/CippDeployCompliancePolicyDrawer.jsx'
import { useDialog } from '../../../../hooks/use-dialog'
import { PermissionButton } from '../../../../utils/permissions'

const Page = () => {
  const addDialog = useDialog()

  const actions = [
    {
      label: 'Delete Template',
      type: 'POST',
      icon: <CippIcons.Delete />,
      url: '/api/RemoveAutoSensitivityLabelPolicyTemplate',
      customDataformatter: (row) => ({ ID: row.GUID }),
      confirmText:
        'Delete the template for auto-labeling policy [Name]? Auto-labeling policies in tenants are not changed.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicyTemplates*'],
      hideBulk: true,
      color: 'danger',
    },
  ]

  return (
    <>
      <CippTablePage
        title="Auto-labeling Policy Templates"
        apiUrl="/api/ListAutoSensitivityLabelPolicyTemplates"
        apiData={{ tenantFilter: undefined, tenantGroup: undefined }}
        queryKey="ListAutoSensitivityLabelPolicyTemplates"
        tenantInTitle={false}
        actions={actions}
        offCanvas={{
          extendedInfoFields: [
            'Name',
            'Comment',
            'Label',
            'ReplacesExistingLabels',
            'Locations',
            'RuleCount',
            'Rules',
            'GUID',
          ],
          actions,
        }}
        simpleColumns={[
          'Name',
          'Label',
          'RuleCount',
          'Locations',
          'ReplacesExistingLabels',
          'GUID',
        ]}
        cardButton={
          <>
            <CippDeployCompliancePolicyDrawer
              mode="AutoSensitivityLabelPolicy"
              requiredPermissions={['Security.SensitivityLabel.ReadWrite']}
              PermissionButton={PermissionButton}
            />
            <PermissionButton
              requiredPermissions={['Security.SensitivityLabel.ReadWrite']}
              onClick={addDialog.handleOpen}
              startIcon={<CippIcons.Add />}
            >
              Add Template from JSON
            </PermissionButton>
          </>
        }
      />
      <CippApiDialog
        title="Add Auto-labeling Policy Template"
        createDialog={addDialog}
        fields={[
          {
            type: 'textField',
            name: 'PowerShellCommand',
            label: 'Template (JSON)',
            multiline: true,
            rows: 14,
            validators: { required: 'Please enter the template as JSON.' },
          },
        ]}
        api={{
          type: 'POST',
          url: '/api/AddAutoSensitivityLabelPolicyTemplate',
          customDataformatter: (row, action, formData) => ({
            PowerShellCommand: formData.PowerShellCommand,
          }),
          confirmText:
            'Paste the template as JSON. A template holds the label to apply, All locations and the rules, and no mode: a deploy creates the policy in simulation mode and starts its simulation.',
          relatedQueryKeys: ['ListAutoSensitivityLabelPolicyTemplates*'],
        }}
      />
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)
export default Page
