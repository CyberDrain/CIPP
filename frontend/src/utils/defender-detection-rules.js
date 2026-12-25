const options = (labels) =>
  Object.entries(labels).map(([value, label]) => ({ value, label }))

export const toOption = (list, value) =>
  value
    ? (list.find((option) => option.value === value) ?? { label: value, value })
    : null

export const FREQUENCY_OPTIONS = options({
  PT0S: 'Near real time',
  PT1H: 'Every hour',
  PT3H: 'Every 3 hours',
  PT12H: 'Every 12 hours',
  P1D: 'Every 24 hours',
})

export const SEVERITY_OPTIONS = options({
  informational: 'Informational',
  low: 'Low',
  medium: 'Medium',
  high: 'High',
})

export const TACTIC_OPTIONS = options({
  Reconnaissance: 'Reconnaissance',
  ResourceDevelopment: 'Resource development',
  InitialAccess: 'Initial access',
  Execution: 'Execution',
  Persistence: 'Persistence',
  PrivilegeEscalation: 'Privilege escalation',
  DefenseEvasion: 'Defence evasion',
  CredentialAccess: 'Credential access',
  Discovery: 'Discovery',
  LateralMovement: 'Lateral movement',
  Collection: 'Collection',
  CommandAndControl: 'Command and control',
  Exfiltration: 'Exfiltration',
  Impact: 'Impact',
})

// Every entity type and identifier of Microsoft Graph's entityMappingConfiguration
export const ENTITY_TYPES = {
  accounts: {
    label: 'Account',
    identifiers: {
      aadUserIdColumn: 'Entra user ID',
      upnColumn: 'User principal name',
      sidColumn: 'SID',
      nameColumn: 'Account name',
      ntDomainColumn: 'NT domain',
      dnsDomainColumn: 'DNS domain',
      upnSuffixColumn: 'UPN suffix',
    },
  },
  hosts: {
    label: 'Device',
    identifiers: {
      deviceIdColumn: 'Device ID',
      nameColumn: 'Device name',
      dnsDomainColumn: 'DNS domain',
      netBiosNameColumn: 'NetBIOS name',
      ntDomainColumn: 'NT domain',
    },
  },
  mailboxes: {
    label: 'Mailbox',
    identifiers: { primaryAddressColumn: 'Primary address' },
  },
  mailMessages: {
    label: 'Email message',
    identifiers: {
      networkMessageIdColumn: 'Network message ID',
      recipientColumn: 'Recipient',
      senderColumn: 'Sender',
      subjectColumn: 'Subject',
    },
  },
  ips: {
    label: 'IP address',
    identifiers: { addressColumn: 'Address', scopeColumn: 'Scope' },
  },
  urls: { label: 'URL', identifiers: { addressColumn: 'Address' } },
  files: {
    label: 'File',
    identifiers: {
      nameColumn: 'File name',
      sha1Column: 'SHA-1',
      sha256Column: 'SHA-256',
    },
  },
  processes: {
    label: 'Process',
    identifiers: { sha1Column: 'SHA-1', sha256Column: 'SHA-256' },
  },
  cloudApplications: {
    label: 'Cloud application',
    identifiers: { appIdColumn: 'Application ID', nameColumn: 'Name' },
  },
  oAuthApplications: {
    label: 'OAuth application',
    identifiers: { oAuthAppIdColumn: 'Application ID' },
  },
  dns: {
    label: 'DNS record',
    identifiers: {
      domainNameColumn: 'Domain name',
      hostIpAddressColumn: 'Host IP address',
      serverIpColumn: 'Server IP address',
    },
  },
  registryValues: {
    label: 'Registry value',
    identifiers: { keyColumn: 'Key', valueNameColumn: 'Value name' },
  },
  securityGroups: {
    label: 'Security group',
    identifiers: {
      objectIdColumn: 'Object ID',
      sidColumn: 'SID',
      distinguishedNameColumn: 'Distinguished name',
    },
  },
  azureResources: {
    label: 'Azure resource',
    identifiers: { resourceIdColumn: 'Resource ID' },
  },
  amazonResources: {
    label: 'AWS resource',
    identifiers: { amazonResourceIdColumn: 'Resource ID' },
  },
  googleCloudResources: {
    label: 'Google Cloud resource',
    identifiers: { fullResourceNameColumn: 'Full resource name' },
  },
  mailClusters: {
    label: 'Email cluster',
    identifiers: { queryColumn: 'Query', sourceColumn: 'Source' },
  },
}

export const ENTITY_OPTIONS = Object.entries(ENTITY_TYPES).map(
  ([value, type]) => ({ value, label: type.label })
)

const TECHNIQUE = /^T\d{4}(\.\d{3})?$/

export const splitTechniques = (text) =>
  String(text ?? '')
    .toUpperCase()
    .split(/[\s,;]+/)
    .filter(Boolean)

export const validTechniques = (text) =>
  splitTechniques(text).every((id) => TECHNIQUE.test(id)) ||
  'Use technique IDs such as T1098 or T1098.005, separated by commas'

const toTechniques = (text) => {
  const techniques = new Map()
  for (const id of splitTechniques(text)) {
    const [parent, sub] = id.split('.')
    if (!techniques.has(parent)) techniques.set(parent, [])
    if (sub) techniques.get(parent).push(id)
  }
  return [...techniques].map(([technique, subTechniques]) =>
    subTechniques.length ? { technique, subTechniques } : { technique }
  )
}

const list = (value) => [value ?? []].flat()

export const emptyTemplateForm = {
  displayName: '',
  alertTitle: '',
  alertDescription: '',
  recommendedActions: '',
  severity: toOption(SEVERITY_OPTIONS, 'medium'),
  frequency: toOption(FREQUENCY_OPTIONS, 'PT1H'),
  queryText: '',
  tactics: [{ tactic: null, techniques: '' }],
  entities: [{ type: null, columns: {} }],
  customDetails: [],
}

export const templateToForm = (template) => ({
  displayName: template.displayName ?? '',
  alertTitle: template.alertTitle ?? '',
  alertDescription: template.alertDescription ?? '',
  recommendedActions: template.recommendedActions ?? '',
  severity: toOption(SEVERITY_OPTIONS, template.severity),
  frequency: toOption(FREQUENCY_OPTIONS, template.frequency),
  queryText: template.queryText ?? '',
  tactics: list(template.tactics).map((tactic) => ({
    tactic: toOption(TACTIC_OPTIONS, tactic.tactic),
    techniques: list(tactic.techniques)
      .flatMap((technique) => {
        const subs = list(technique.subTechniques)
        return subs.length ? subs : [technique.technique]
      })
      .join(', '),
  })),
  entities: Object.entries(template.entityMappings ?? {}).flatMap(
    ([type, entries]) =>
      list(entries).map((columns) => ({
        type: toOption(ENTITY_OPTIONS, type),
        columns: { ...columns },
      }))
  ),
  customDetails: Object.entries(template.customDetails ?? {}).map(
    ([name, column]) => ({ name, column })
  ),
})

export const formToTemplate = (values) => {
  const entityMappings = {}
  for (const entity of values.entities ?? []) {
    const type = entity.type?.value
    if (!type) continue
    const entry = {}
    for (const identifier of Object.keys(
      ENTITY_TYPES[type]?.identifiers ?? entity.columns ?? {}
    )) {
      const column = String(entity.columns?.[identifier] ?? '').trim()
      if (column) entry[identifier] = column
    }
    if (Object.keys(entry).length) (entityMappings[type] ??= []).push(entry)
  }
  const customDetails = Object.fromEntries(
    (values.customDetails ?? [])
      .map((detail) => [
        String(detail.name ?? '').trim(),
        String(detail.column ?? '').trim(),
      ])
      .filter(([name, column]) => name && column)
  )
  return {
    displayName: values.displayName,
    alertTitle: values.alertTitle,
    alertDescription: values.alertDescription,
    severity: values.severity?.value,
    frequency: values.frequency?.value,
    queryText: values.queryText,
    recommendedActions: values.recommendedActions || undefined,
    tactics: (values.tactics ?? [])
      .filter((row) => row.tactic?.value)
      .map((row) => ({
        tactic: row.tactic.value,
        techniques: toTechniques(row.techniques),
      })),
    entityMappings,
    customDetails: Object.keys(customDetails).length
      ? customDetails
      : undefined,
  }
}
