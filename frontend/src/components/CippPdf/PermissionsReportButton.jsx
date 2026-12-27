import { SectionedReportButton } from './SectionedReportButton'

export const PERMISSIONS_REPORT_SECTIONS = [
  {
    key: 'tenantWide',
    label: 'Tenant-wide grants',
    description: 'Access given to Everyone or All Users.',
  },
  {
    key: 'external',
    label: 'External and guest access',
    description: 'Permissions held by guests and external identities.',
  },
  {
    key: 'fullControl',
    label: 'Directly granted Full Control',
    description: "Full Control held outside a site's Owners group.",
  },
  {
    key: 'libraries',
    label: 'Libraries with their own permissions',
    description: 'Libraries that no longer inherit from their site.',
  },
  {
    key: 'recommendations',
    label: 'Recommendations',
    description: 'What to do about the findings.',
  },
  {
    key: 'appendix',
    label: 'Appendix',
    description: 'Every assignment on a library with its own permissions.',
  },
]

// Rendered server-side by ExecGetPermissionsReportPdf from the cached permissions scan.
export const PermissionsReportButton = ({ permissionsData, tenantName }) => (
  <SectionedReportButton
    reportName="Permissions Report"
    url="/api/ExecGetPermissionsReportPdf"
    brandingKey="permissions"
    sections={PERMISSIONS_REPORT_SECTIONS}
    tenantName={tenantName}
    disabled={!permissionsData?.summary}
    tooltip="Generate a client-ready PDF of the permission findings"
    errorText="The report could not be generated. Ensure the permissions data has been synced for this tenant."
  />
)

export default PermissionsReportButton
