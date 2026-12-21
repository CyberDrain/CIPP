import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../label-policies/tabOptions.json'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippDeployCompliancePolicyDrawer } from '../../../../components/CippComponents/CippDeployCompliancePolicyDrawer.jsx'
import { PermissionButton } from '../../../../utils/permissions'

const Page = () => {
  const actions = [
    {
      label: 'Delete Template',
      type: 'POST',
      icon: <CippIcons.Delete />,
      url: '/api/RemoveSensitivityLabelPolicyTemplate',
      customDataformatter: (row) => ({ ID: row.GUID }),
      confirmText:
        'Delete the template for label policy [Name]? Label policies in tenants are not changed.',
      relatedQueryKeys: ['ListSensitivityLabelPolicyTemplates*'],
      hideBulk: true,
      color: 'danger',
    },
  ]

  return (
    <CippTablePage
      title="Sensitivity Label Policy Templates"
      apiUrl="/api/ListSensitivityLabelPolicyTemplates"
      apiData={{ tenantFilter: undefined, tenantGroup: undefined }}
      queryKey="ListSensitivityLabelPolicyTemplates"
      tenantInTitle={false}
      actions={actions}
      offCanvas={{
        extendedInfoFields: [
          'Name',
          'Comment',
          'Labels',
          'ExchangeLocation',
          'AdvancedSettings',
          'GUID',
        ],
        actions,
      }}
      simpleColumns={['Name', 'Comment', 'GUID']}
      cardButton={
        <CippDeployCompliancePolicyDrawer
          mode="SensitivityLabelPolicy"
          requiredPermissions={['Security.SensitivityLabel.ReadWrite']}
          PermissionButton={PermissionButton}
        />
      }
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)
export default Page
