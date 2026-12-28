import { useState } from 'react'
import { Button } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../indicators/tabOptions.json'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippDefenderIndicatorTemplateDrawer } from '../../../../components/CippComponents/CippDefenderIndicatorTemplateDrawer.jsx'
import { usePermissions } from '../../../../hooks/use-permissions'
import { CippIcons } from '../../../../utils/icon-registry'

const Page = () => {
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Security.Defender.ReadWrite'])
  const [drawerVisible, setDrawerVisible] = useState(false)
  const [editData, setEditData] = useState(null)

  const actions = [
    {
      label: 'Edit Template',
      noConfirm: true,
      customFunction: (row) => {
        setEditData(row)
        setDrawerVisible(true)
      },
      icon: <CippIcons.Edit />,
      color: 'primary',
      hideBulk: true,
      condition: () => canWrite,
    },
    {
      label: 'Delete Template',
      type: 'POST',
      url: '/api/RemoveDefenderIndicatorTemplate',
      data: { ID: 'GUID' },
      confirmText:
        'Delete the template [templateName]? Indicators it already created stay in your tenants. To take them back, save the template with no values, let the baseline run once, then delete it.',
      relatedQueryKeys: ['ListDefenderIndicatorTemplates*'],
      multiPost: false,
      icon: <CippIcons.Delete />,
      color: 'danger',
      condition: () => canWrite,
    },
  ]

  return (
    <>
      <CippTablePage
        title="Defender Indicator Templates"
        tenantInTitle={false}
        apiUrl="/api/ListDefenderIndicatorTemplates"
        queryKey="ListDefenderIndicatorTemplates"
        actions={actions}
        offCanvas={{
          extendedInfoFields: [
            'templateName',
            'indicatorType',
            'action',
            'values',
            'title',
            'description',
            'severity',
            'GUID',
          ],
        }}
        simpleColumns={[
          'templateName',
          'indicatorType',
          'action',
          'valueCount',
          'title',
          'description',
          'severity',
        ]}
        cardButton={
          canWrite ? (
            <Button
              onClick={() => {
                setEditData(null)
                setDrawerVisible(true)
              }}
              startIcon={<CippIcons.PlaylistAdd />}
            >
              Add Template
            </Button>
          ) : null
        }
      />
      <CippDefenderIndicatorTemplateDrawer
        visible={drawerVisible}
        editData={editData}
        onClose={() => {
          setDrawerVisible(false)
          setEditData(null)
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
