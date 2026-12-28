import { useState } from 'react'
import { Alert, Button } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../detection-rules/tabOptions.json'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippCodeBlock } from '../../../../components/CippComponents/CippCodeBlock'
import {
  CippDefenderDetectionRuleTemplateDrawer,
  NEW_RULE_NOTE,
} from '../../../../components/CippComponents/CippDefenderDetectionRuleTemplateDrawer.jsx'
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
      url: '/api/RemoveDefenderDetectionRuleTemplate',
      data: { ID: 'GUID' },
      confirmText:
        'Delete the template [displayName]? Rules it already created stay in your tenants: remove them on the Custom Detections page.',
      relatedQueryKeys: ['ListDefenderDetectionRuleTemplates*'],
      multiPost: false,
      icon: <CippIcons.Delete />,
      color: 'danger',
      condition: () => canWrite,
    },
  ]

  return (
    <>
      <CippTablePage
        title="Custom Detection Templates"
        tenantInTitle={false}
        apiUrl="/api/ListDefenderDetectionRuleTemplates"
        queryKey="ListDefenderDetectionRuleTemplates"
        actions={actions}
        tableFilter={
          <Alert severity="info">
            Assign a template with the Defender Custom Detection Template
            standard in a baseline. {NEW_RULE_NOTE}
          </Alert>
        }
        offCanvas={{
          size: 'md',
          extendedInfoFields: [
            'displayName',
            'alertTitle',
            'alertDescription',
            'recommendedActions',
            'severity',
            'runs',
            'tacticNames',
            'GUID',
          ],
          children: (row) => (
            <CippCodeBlock code={row.queryText ?? ''} language="kusto" />
          ),
        }}
        simpleColumns={[
          'displayName',
          'alertTitle',
          'severity',
          'runs',
          'tacticNames',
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
      <CippDefenderDetectionRuleTemplateDrawer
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
