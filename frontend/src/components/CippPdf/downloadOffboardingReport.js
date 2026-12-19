import { downloadServerPdf } from './useServerPdf'

const ERRORS = {
  400: 'The offboarding has not finished yet. Download the report once it has finished.',
  404: 'Offboarding records are kept for 30 days. The report for this offboarding is no longer available.',
}

/**
 * Saves the customer report of a finished offboarding task. Resolves to nothing, or to the message
 * to show the technician when the report could not be downloaded.
 */
export const downloadOffboardingReport = ({ tenantFilter, taskId, username }) =>
  downloadServerPdf(
    '/api/ExecGetOffboardingReportPdf',
    { tenantFilter, TaskId: taskId },
    `Offboarding_Report_${String(username ?? 'user').replace(/[^a-zA-Z0-9]/g, '_')}.pdf`
  ).then(
    () => null,
    (status) =>
      ERRORS[status] ?? 'The offboarding report could not be generated.'
  )
