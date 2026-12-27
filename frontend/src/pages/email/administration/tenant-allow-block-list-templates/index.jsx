import { useState } from 'react'
import { CippIcons } from '../../../../utils/icon-registry'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../tenant-allow-block-lists/tabOptions.json'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import CippJsonView from '../../../../components/CippFormPages/CippJSONView'
import { CippTenantAllowBlockListTemplateDrawer } from '../../../../components/CippComponents/CippTenantAllowBlockListTemplateDrawer.jsx'
import { CippTenantAllowBlockListDeployDrawer } from '../../../../components/CippComponents/CippTenantAllowBlockListDeployDrawer.jsx'
import { Stack } from '@mui/system'

const Page = () => {
  const pageTitle = 'Tenant Allow/Block List Templates'
  const [editDrawerVisible, setEditDrawerVisible] = useState(false)
  const [editData, setEditData] = useState(null)
  const [deployTemplate, setDeployTemplate] = useState(null)

  const actions = [
    {
      label: 'Deploy Template',
      noConfirm: true,
      customFunction: (row) => setDeployTemplate(row),
      icon: <CippIcons.RocketLaunch />,
      color: 'primary',
      hideBulk: true,
    },
    {
      label: 'Edit Template',
      noConfirm: true,
      customFunction: (row) => {
        setEditData(row)
        setEditDrawerVisible(true)
      },
      icon: <CippIcons.Edit />,
      color: 'primary',
    },
    {
      label: 'Delete Template',
      type: 'POST',
      url: '/api/RemoveTenantAllowBlockListTemplate',
      data: { ID: 'GUID' },
      confirmText: 'Do you want to delete this template?',
      multiPost: false,
      icon: <CippIcons.Delete />,
      color: 'danger',
    },
  ]

  const offCanvas = {
    children: (row) => <CippJsonView object={row} defaultOpen={true} />,
    size: 'lg',
  }

  const simpleColumns = [
    'templateName',
    'entries',
    'listType',
    'listMethod',
    'notes',
    'NoExpiration',
    'RemoveAfter',
  ]

  return (
    <>
      <CippTablePage
        title={pageTitle}
        tenantInTitle={false}
        apiUrl="/api/ListTenantAllowBlockListTemplates"
        queryKey="ListTenantAllowBlockListTemplates"
        actions={actions}
        offCanvas={offCanvas}
        simpleColumns={simpleColumns}
        cardButton={
          <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
            <CippTenantAllowBlockListDeployDrawer />
            <CippTenantAllowBlockListTemplateDrawer />
          </Stack>
        }
      />
      <CippTenantAllowBlockListTemplateDrawer
        editData={editData}
        drawerVisible={editDrawerVisible}
        setDrawerVisible={(visible) => {
          setEditDrawerVisible(visible)
          if (!visible) setEditData(null)
        }}
      />
      <CippTenantAllowBlockListDeployDrawer
        template={deployTemplate}
        drawerVisible={!!deployTemplate}
        setDrawerVisible={(visible) => {
          if (!visible) setDeployTemplate(null)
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
