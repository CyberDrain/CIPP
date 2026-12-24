import { Button } from '@mui/material'
import Link from 'next/link'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../groups/tabOptions.json'
import { useCallback } from 'react'
import { useSettings } from '../../../../hooks/use-settings'
import { useAudienceGroups } from '../../../../hooks/use-audience-groups'
import { isMultiTenant } from '../../../../utils/tenant-selection'
import { ApiGetCall } from '../../../../api/ApiCall'
import { CippPolicyImportDrawer } from '../../../../components/CippComponents/CippPolicyImportDrawer.jsx'
import { PermissionButton } from '../../../../utils/permissions'

const Page = () => {
  const { currentTenant } = useSettings()
  const multiTenant = isMultiTenant(currentTenant)
  const { byAudienceId } = useAudienceGroups(currentTenant)
  const integrations = ApiGetCall({
    url: '/api/ListExtensionsConfig',
    queryKey: 'Integrations',
    refetchOnMount: false,
    refetchOnReconnect: false,
  })
  // Where each audience's group is in the selected tenant(s).
  const addGroups = useCallback(
    (rows) =>
      rows.map((row) => {
        const targets = byAudienceId.get(row.GUID) ?? []
        return {
          ...row,
          groupId: multiTenant ? undefined : targets[0]?.GroupId,
          tenants: targets.length,
        }
      }),
    [byAudienceId, multiTenant]
  )
  const actions = [
    {
      label: 'View Group',
      icon: <CippIcons.EyeIcon />,
      link: `/identity/administration/groups/group?groupId=[groupId]&tenantFilter=${currentTenant}`,
      condition: (row) => Boolean(row.groupId),
    },
    {
      label: 'Find Groups',
      icon: <CippIcons.Search />,
      link: '/identity/administration/groups?search=[name]',
      condition: (row) => multiTenant && row.tenants > 0,
    },
    {
      label: 'Edit Audience',
      pinned: true,
      icon: <CippIcons.Edit />,
      link: '/identity/administration/audiences/edit?id=[GUID]',
    },
    {
      label: 'Save to GitHub',
      type: 'POST',
      url: '/api/ExecCommunityRepo',
      icon: <CippIcons.GitHub />,
      data: { Action: 'UploadTemplate', GUID: 'GUID' },
      fields: [
        {
          label: 'Repository',
          name: 'FullName',
          type: 'select',
          api: {
            url: '/api/ListCommunityRepos',
            data: { WriteAccess: true },
            queryKey: 'CommunityRepos-Write',
            dataKey: 'Results',
            valueField: 'FullName',
            labelField: 'FullName',
          },
          multiple: false,
          creatable: false,
          required: true,
          validators: {
            required: { value: true, message: 'This field is required' },
          },
        },
        {
          label: 'Commit Message',
          placeholder: 'Enter a commit message for adding this file to GitHub',
          name: 'Message',
          type: 'textField',
          multiline: true,
          required: true,
          rows: 4,
        },
      ],
      confirmText:
        'Save the audience [name] to the selected repository? Audiences it uses are saved with it.',
      condition: () =>
        integrations.isSuccess && integrations?.data?.GitHub?.Enabled,
    },
    {
      label: 'Delete Audience',
      type: 'POST',
      url: '/api/RemoveAudienceTemplate',
      icon: <CippIcons.Delete />,
      data: { ID: 'GUID' },
      confirmText:
        'Delete the audience [name]? Its groups stay in each tenant with their current members, and are no longer kept up to date.',
      multiPost: false,
    },
  ]

  return (
    <CippTablePage
      title="Audiences"
      apiUrl="/api/ListAudienceTemplates"
      queryKey="ListAudienceTemplates"
      tenantInTitle={false}
      actions={actions}
      dataTransform={addGroups}
      cardButton={
        <>
          <Button
            component={Link}
            href="/identity/administration/audiences/add"
            startIcon={<CippIcons.AddBox />}
          >
            Add Audience
          </Button>
          <CippPolicyImportDrawer
            buttonText="Browse Catalog"
            requiredPermissions={['Identity.Group.ReadWrite']}
            PermissionButton={PermissionButton}
            mode="Audience"
          />
        </>
      }
      simpleColumns={[
        'name',
        'description',
        'groupType',
        'adoptExisting',
        'recreateIfMissing',
        'maxRemovalPercent',
        'tenants',
        'isSynced',
        'source',
      ]}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={true} tenantGroupSupport={true}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
