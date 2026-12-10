import { Alert, Stack, Typography } from '@mui/material'
import { CippPropertyListCard } from '../CippCards/CippPropertyListCard'

const COPILOT_LOCATIONS = [
  'Copilot.M365',
  '470f2276-e011-4e9d-a6ec-20768be3a4b0',
]

const LOCATION_FIELDS = [
  ['ExchangeLocation', 'Exchange'],
  ['SharePointLocation', 'SharePoint'],
  ['SharePointLocationException', 'SharePoint exceptions'],
  ['OneDriveLocation', 'OneDrive'],
  ['OneDriveLocationException', 'OneDrive exceptions'],
  ['TeamsLocation', 'Teams'],
  ['TeamsLocationException', 'Teams exceptions'],
  ['EndpointDlpLocation', 'Devices'],
  ['EndpointDlpLocationException', 'Device exceptions'],
  ['OnPremisesScannerDlpLocation', 'On-premises scanner'],
  ['OnPremisesScannerDlpLocationException', 'On-premises scanner exceptions'],
  ['ThirdPartyAppDlpLocation', 'Third-party apps'],
  ['ThirdPartyAppDlpLocationException', 'Third-party app exceptions'],
  ['PowerBIDlpLocation', 'Power BI'],
  ['PowerBIDlpLocationException', 'Power BI exceptions'],
]

const SENDER_FIELDS = [
  ['ExchangeSenderMemberOf', 'Email from members of'],
  ['ExchangeSenderMemberOfException', 'Except email from members of'],
  ['OneDriveSharedBy', 'OneDrive files shared by'],
  ['OneDriveSharedByMemberOf', 'OneDrive files shared by members of'],
  ['ExceptIfOneDriveSharedBy', 'Except OneDrive files shared by'],
  [
    'ExceptIfOneDriveSharedByMemberOf',
    'Except OneDrive files shared by members of',
  ],
]

const toList = (value) => {
  if (value === undefined || value === null || value === '') return []
  return Array.isArray(value) ? value : [value]
}

const parseJson = (value) => {
  try {
    return JSON.parse(value)
  } catch {
    return null
  }
}

const memberName = (entry) => {
  const member =
    typeof entry === 'string' && entry.trim().startsWith('{')
      ? parseJson(entry)
      : entry
  if (member && typeof member === 'object') {
    return (
      member.DisplayName ||
      member.PrimarySmtpAddress ||
      member.Name ||
      member.Identity
    )
  }
  return member
}

const listItems = (row, fields) =>
  fields
    .map(([field, label]) => ({
      label,
      names: toList(row?.[field]).map(memberName).filter(Boolean),
    }))
    .filter((item) => item.names.length > 0)
    .map(({ label, names }) => ({ label, value: names.join(', ') }))

const adminUnitCount = (row) => {
  const constraints =
    typeof row?.PolicyConstraints === 'string'
      ? parseJson(row.PolicyConstraints)
      : row?.PolicyConstraints
  return new Set(
    [
      ...toList(row?.PolicyRBACScopes),
      ...toList(constraints?.AdministrativeUnit),
    ].filter(Boolean)
  ).size
}

const copilotItem = (row, limited) => {
  const locations =
    typeof row?.Locations === 'string'
      ? parseJson(row.Locations)
      : row?.Locations
  const copilot = toList(locations).find((entry) =>
    COPILOT_LOCATIONS.includes(entry?.Location)
  )
  if (!copilot) return []
  const included = toList(copilot.Inclusions).map(memberName).filter(Boolean)
  const excluded = toList(copilot.Exclusions).map(memberName).filter(Boolean)
  const who =
    included.length === 0 || included.includes('All')
      ? limited
        ? 'Everyone in its administrative units'
        : 'Everyone'
      : included.join(', ')
  return [
    {
      label: 'Microsoft 365 Copilot',
      value:
        excluded.length > 0 ? `${who}, except ${excluded.join(', ')}` : who,
    },
  ]
}

const sensitiveTypeNames = (rule) =>
  toList(rule?.ContentContainsSensitiveInformation)
    .map((item) =>
      Array.isArray(item)
        ? item.find((pair) => pair?._key === 'name')?._value
        : item?.name
    )
    .filter(Boolean)

const ruleFlag = (value, whenTrue, whenFalse) => {
  if (typeof value === 'string' && /^%[^%\s"]+%$/.test(value)) {
    return `Set per tenant (${value})`
  }
  return value === true ? whenTrue : whenFalse
}

const ruleItems = (rule) => {
  const items = [
    { label: 'Status', value: ruleFlag(rule?.Disabled, 'Off', 'On') },
    {
      label: 'Blocks access',
      value: ruleFlag(rule?.BlockAccess, 'Yes', 'No'),
    },
  ]
  if (rule?.ReportSeverityLevel)
    items.push({ label: 'Severity', value: rule.ReportSeverityLevel })
  const names = sensitiveTypeNames(rule)
  if (names.length > 0) {
    const shown = names.slice(0, 10).join(', ')
    items.push({
      label: 'Sensitive information types',
      value:
        names.length > 10 ? `${shown} and ${names.length - 10} more` : shown,
    })
  } else if (
    (rule?.IsAdvancedRule !== false && rule?.AdvancedRule) ||
    toList(rule?.ContentContainsSensitiveInformation).length > 0
  ) {
    items.push({
      label: 'Sensitive information types',
      value: 'Advanced condition',
    })
  }
  return items
}

const DlpRules = ({ rules }) => {
  const list = toList(rules).filter(Boolean)
  if (list.length === 0) {
    return (
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        No rules.
      </Typography>
    )
  }
  return (
    <>
      <Typography variant="h6">Rules</Typography>
      {list.map((rule, index) => (
        <CippPropertyListCard
          cardSx={{ width: '100%' }}
          key={`${rule?.Name}-${index}`}
          title={rule?.Name}
          propertyItems={ruleItems(rule)}
        />
      ))}
    </>
  )
}

export const CippDlpPolicyDetails = ({ row }) => {
  const units = adminUnitCount(row)
  const scope = [
    ...(units > 0
      ? [
          {
            label: 'Administrative units',
            value: `Limited to ${units} administrative unit${units === 1 ? '' : 's'}`,
          },
        ]
      : []),
    ...listItems(row, SENDER_FIELDS),
    ...copilotItem(row, units > 0),
  ]
  return (
    <Stack spacing={2} sx={{ py: 1 }}>
      {scope.length > 0 && (
        <CippPropertyListCard
          title="Who it applies to"
          propertyItems={scope}
          cardSx={{ width: '100%' }}
        />
      )}
      <DlpRules rules={row?.AssociatedRules} />
    </Stack>
  )
}

export const CippDlpTemplateDetails = ({ row }) => {
  const scope = [
    ...listItems(row, LOCATION_FIELDS),
    ...listItems(row, SENDER_FIELDS),
    ...copilotItem(row),
  ]
  return (
    <Stack spacing={2} sx={{ py: 1 }}>
      <Alert severity="info">
        {row?.CompleteSnapshot === true
          ? 'Complete copy of the policy. Repair by a baseline or standard can clear settings and remove Exchange, SharePoint and OneDrive locations the template lacks; Deploy DLP Policy only adds and changes.'
          : "Partial copy of the policy. Deploying it only adds and changes what it holds, except that a rule's on or off, access blocking and severity settings it leaves out go back to Microsoft's defaults."}
      </Alert>
      {scope.length > 0 && (
        <CippPropertyListCard
          title="Where it applies"
          propertyItems={scope}
          cardSx={{ width: '100%' }}
        />
      )}
      <DlpRules rules={row?.RuleParams} />
    </Stack>
  )
}
