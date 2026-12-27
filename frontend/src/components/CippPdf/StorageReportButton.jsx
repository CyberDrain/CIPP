import { SectionedReportButton } from './SectionedReportButton'

export const STORAGE_REPORT_SECTIONS = [
  {
    key: 'largest',
    label: 'Largest sites and OneDrive accounts',
    description: 'Where storage is used, site by site and person by person.',
  },
  {
    key: 'versions',
    label: 'Version history',
    description: 'Storage held by old file versions. Needs a cleanup scan.',
  },
  {
    key: 'cleanup',
    label: 'Recycle bins and inactive sites',
    description: 'Deleted files still using storage, and sites nobody uses.',
  },
  {
    key: 'owners',
    label: 'Sites without an active owner',
    description: 'Sites whose owners are missing or all disabled.',
  },
  {
    key: 'recommendations',
    label: 'Recommendations',
    description: 'What to do about the findings.',
  },
]

// Rendered server-side by ExecGetStorageReportPdf from the cached usage sync and cleanup scan.
export const StorageReportButton = ({ tenantName, disabled = false }) => (
  <SectionedReportButton
    reportName="Storage Report"
    url="/api/ExecGetStorageReportPdf"
    brandingKey="storage"
    sections={STORAGE_REPORT_SECTIONS}
    tenantName={tenantName}
    disabled={disabled}
    tooltip="Generate a client-ready PDF of storage use, version history and cleanup opportunities"
    errorText="The report could not be generated. Ensure the storage usage has been synced for this tenant."
  />
)

export default StorageReportButton
