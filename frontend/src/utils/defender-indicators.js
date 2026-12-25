const FILE_ACTIONS = ['Allowed', 'Audit', 'Warn', 'Block', 'BlockAndRemediate']
const NETWORK_ACTIONS = ['Allowed', 'Audit', 'Warn', 'Block']

export const DEFENDER_INDICATOR_TYPES = {
  FileSha256: {
    label: 'File (SHA-256 hash)',
    actions: FILE_ACTIONS,
    example: 'a 64 character SHA-256 hash',
  },
  FileSha1: {
    label: 'File (SHA-1 hash)',
    actions: FILE_ACTIONS,
    example: 'a 40 character SHA-1 hash',
  },
  FileMd5: {
    label: 'File (MD5 hash)',
    actions: FILE_ACTIONS,
    example: 'a 32 character MD5 hash',
  },
  CertificateThumbprint: {
    label: 'Certificate (SHA-1 thumbprint)',
    actions: ['Allowed', 'BlockAndRemediate'],
    example: 'the 40 character SHA-1 thumbprint of the signing certificate',
  },
  IpAddress: {
    label: 'IP address',
    actions: NETWORK_ACTIONS,
    example:
      'a single public IPv4 address, or an IPv6 address written in full as eight groups of four digits',
  },
  Url: {
    label: 'URL',
    actions: NETWORK_ACTIONS,
    example: 'a full URL starting with http:// or https://',
  },
  DomainName: {
    label: 'Domain',
    actions: NETWORK_ACTIONS,
    example: 'a domain name such as example.com, without http:// or a path',
  },
}

const ACTION_LABELS = {
  Allowed: 'Allow',
  Audit: 'Audit: allow it and raise an alert in Defender',
  Warn: 'Warn: show a warning the user can bypass',
  Block: 'Block',
  BlockAndRemediate: 'Block and remediate: block it and quarantine the file',
}

export const SEVERITY_OPTIONS = ['Informational', 'Low', 'Medium', 'High'].map(
  (value) => ({ label: value, value })
)

export const allowEffect = (type, tenants = 'the selected tenants') => {
  if (type === 'CertificateThumbprint') {
    return `Microsoft Defender Antivirus will trust every file signed with this certificate and will not detect or block those files on any device in ${tenants}.`
  }
  if (type?.startsWith('File')) {
    return `Microsoft Defender Antivirus will trust this file and will not detect or block it on any device in ${tenants}, even if it is malicious.`
  }
  return `Devices in ${tenants} will be able to reach this address even where Defender would otherwise block it or show a warning. An Allow indicator takes precedence over Block and Warn indicators for the same address.`
}

export const actionLabel = (type, action) =>
  type === 'CertificateThumbprint' && action === 'BlockAndRemediate'
    ? 'Block'
    : ACTION_LABELS[action]

export const splitValues = (text) => [
  ...new Set(
    (text ?? '')
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter(Boolean)
  ),
]

export const plural = (count, word) =>
  `${count} ${word}${count === 1 ? '' : 's'}`
