import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import tabOptions from './tabOptions.json'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { CippAgentBlueprintTemplateDrawer } from '../../../components/CippComponents/CippAgentBlueprintTemplateDrawer'
import { usePermissions } from '../../../hooks/use-permissions.js'
import { CippIcons } from '../../../utils/icon-registry'

const Page = () => {
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Tenant.ApplicationTemplates.ReadWrite'])

  const actions = canWrite
    ? [
        {
          label: 'Edit Template',
          icon: <CippIcons.Edit />,
          multiPost: false,
          hideBulk: true,
          customComponent: (row, { drawerVisible, setDrawerVisible }) => (
            <CippAgentBlueprintTemplateDrawer
              rowAction
              template={row}
              drawerVisible={drawerVisible}
              setDrawerVisible={setDrawerVisible}
            />
          ),
        },
        {
          label: 'Delete Template',
          type: 'POST',
          url: '/api/RemoveAgentBlueprintTemplate',
          data: { ID: 'GUID' },
          relatedQueryKeys: ['ListAgentBlueprintTemplates*'],
          confirmText:
            'Delete the template [displayName]? Blueprints already deployed from it are not changed.',
          icon: <CippIcons.Delete />,
          color: 'danger',
        },
      ]
    : []

  const simpleColumns = [
    'displayName',
    'description',
    'sponsors',
    'agentPermissions',
  ]

  return (
    <CippTablePage
      title="Agent Blueprint Templates"
      tenantInTitle={false}
      apiUrl="/api/ListAgentBlueprintTemplates"
      queryKey="ListAgentBlueprintTemplates-table"
      actions={actions}
      simpleColumns={simpleColumns}
      offCanvas={{ extendedInfoFields: [...simpleColumns, 'GUID'], actions }}
      cardButton={canWrite && <CippAgentBlueprintTemplateDrawer />}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
