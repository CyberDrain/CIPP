import { Layout as DashboardLayout } from '../../../../layouts/index'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'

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
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)
export default Page
