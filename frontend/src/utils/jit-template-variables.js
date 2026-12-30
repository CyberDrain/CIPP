import { applyReportVariables } from '../components/CippPdf/reportTheme'

// Offered by the % popup on the template fields (CippFormComponent forwards autocompleteOptions to
// CippTextFieldWithVariables). Replaces the tenant/system list, which nothing resolves in JIT flows.
const TECHNICIAN = {
  name: 'cipptechnician',
  variable: '%cipptechnician%',
  description: "Signed-in technician's account name before the @",
  type: 'reserved',
  category: 'cipp',
}
const TECHNICIAN_UPN = {
  name: 'cipptechnicianupn',
  variable: '%cipptechnicianupn%',
  description: "Signed-in technician's full account name",
  type: 'reserved',
  category: 'cipp',
}
const TECHNICIAN_DISPLAY_NAME = {
  name: 'cipptechniciandisplayname',
  variable: '%cipptechniciandisplayname%',
  description: "Signed-in technician's display name",
  type: 'reserved',
  category: 'cipp',
}
const TECHNICIAN_FIRST_NAME = {
  name: 'cipptechnicianfirstname',
  variable: '%cipptechnicianfirstname%',
  description: "Signed-in technician's first name",
  type: 'reserved',
  category: 'cipp',
}
const TECHNICIAN_LAST_NAME = {
  name: 'cipptechnicianlastname',
  variable: '%cipptechnicianlastname%',
  description: "Signed-in technician's last name",
  type: 'reserved',
  category: 'cipp',
}
// Username gets the domain appended by the backend, and names can hold spaces or accents a UPN
// rejects, so only the account name is offered there.
export const JIT_USERNAME_VARIABLES = [TECHNICIAN]
export const JIT_TEMPLATE_VARIABLES = [
  TECHNICIAN,
  TECHNICIAN_UPN,
  TECHNICIAN_DISPLAY_NAME,
  TECHNICIAN_FIRST_NAME,
  TECHNICIAN_LAST_NAME,
]

// Technician tokens for JIT Admin templates (#298). Resolved in the browser when a template is
// applied, so the requester sees the final username before submitting. Unknown %tokens% stay as
// written, same as applyReportVariables and Get-CIPPTextReplacement.
export const resolveJitTemplateVariables = (text, technician) => {
  if (!text) return text
  const upn = technician?.upn ?? ''
  return applyReportVariables(text, {
    cipptechnician: upn.split('@')[0],
    cipptechnicianupn: upn,
    cipptechniciandisplayname: technician?.displayName ?? '',
    cipptechnicianfirstname: technician?.givenName ?? '',
    cipptechnicianlastname: technician?.surname ?? '',
  })
}
