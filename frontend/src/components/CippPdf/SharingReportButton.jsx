import { SectionedReportButton } from './SectionedReportButton'

export const SHARING_REPORT_SECTIONS = [
  {
    key: 'anonymous',
    label: 'Anonymous links',
    description: 'Anonymous links that allow editing or never expire.',
  },
  {
    key: 'folders',
    label: 'Shared folders',
    description: 'Folders shared externally or anonymously.',
  },
  {
    key: 'recipients',
    label: 'External recipients',
    description: 'The people outside the organisation holding shares, by name.',
  },
  {
    key: 'concentration',
    label: 'Where sharing concentrates',
    description: 'The libraries with the most sharing links.',
  },
  {
    key: 'recommendations',
    label: 'Recommendations',
    description: 'What to do about the findings.',
  },
]

// Rendered server-side by ExecGetSharingReportPdf from the cached sharing scan.
export const SharingReportButton = ({ sharingData, tenantName }) => (
  <SectionedReportButton
    reportName="Sharing Report"
    url="/api/ExecGetSharingReportPdf"
    brandingKey="sharing"
    sections={SHARING_REPORT_SECTIONS}
    tenantName={tenantName}
    disabled={!sharingData?.summary}
    tooltip="Generate a client-ready PDF of the sharing findings"
    errorText="The report could not be generated. Ensure the sharing data has been synced for this tenant."
  />
)

export default SharingReportButton
