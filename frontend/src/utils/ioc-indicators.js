const wrapping = /^[\s`*_"'<>]+|[\s`*_"'<>,;.]+$/g
const bullet = /^(?:[-*+\u2022\u00B7\u25AA\u25E6\u2023\u2013\u2014]|\d+[.)])\s+/
const label =
  /^(?:ip(?:v[46])?(?: address)?|range|cidr|user[- ]?agent|app(?:lication)?[- ]?id|client[- ]?id)\s*[:=]\s*/i

// Advisories are pasted from chat, mail and web pages: drop the bullet, the label in front
// ("IP: ") and the bold, code and quote marks around an indicator.
export const cleanIndicator = (entry) =>
  String(entry ?? '')
    .replace(wrapping, '')
    .replace(bullet, '')
    .replace(label, '')
    .replace(wrapping, '')

// Indicators typed or pasted into the IOC lookup, one per line. A line of values without
// spaces is also split on commas and semicolons; a user agent has both and stays whole.
export const parseIndicatorText = (text) => [
  ...new Set(
    String(text ?? '')
      .split(/[\r\n]+/)
      .flatMap((line) => {
        const parts = line.split(/[,;]+/).map((part) => part.trim())
        return parts.every((part) => !/\s/.test(cleanIndicator(part)))
          ? parts
          : [line]
      })
      .map(cleanIndicator)
      .filter(Boolean)
  ),
]

const fromEntry = (entry) => {
  if (typeof entry === 'string' || typeof entry === 'number')
    return [String(entry)]
  if (!entry || typeof entry !== 'object') return []
  const value =
    entry.value ?? entry.indicator ?? entry.ioc ?? entry.ip ?? entry.ipAddress
  return typeof value === 'string' ? [value] : []
}

// The indicators in an imported JSON file: a list of texts, a list of objects with a value
// (or indicator, ioc, ip or ipAddress), or an object holding such a list under "indicators".
export const indicatorsFromJson = (json) => {
  const parsed = JSON.parse(json)
  const list = Array.isArray(parsed)
    ? parsed
    : Array.isArray(parsed?.indicators)
      ? parsed.indicators
      : []
  return parseIndicatorText(list.flatMap(fromEntry).join('\n'))
}

// What a lookup checks in each tenant, in the words shown to the person reading the result.
export const iocChecks = {
  SignIns: {
    title: 'Sign-ins',
    how: 'Interactive, non-interactive and app sign-ins.',
  },
  AuditLog: {
    title: 'Activity from these addresses',
    how: 'The Microsoft 365 audit log.',
  },
  AppInstalled: {
    title: 'App installed',
    how: 'When it was added, its permissions and its secrets and certificates.',
  },
  AppCredentials: {
    title: 'Credentials added to the app',
    how: 'Secrets and certificates added in the period.',
  },
  AppChanges: {
    title: 'Changes to the app',
    how: 'Consent, new secrets or certificates, and settings.',
  },
  AppActivity: {
    title: 'Changes made by the app',
    how: 'Users, roles and apps it added or changed.',
  },
  Accounts: {
    title: 'Accounts with the name',
    how: 'Accounts whose sign-in or display name starts with it, also deleted ones.',
  },
  AccountActivity: {
    title: 'Changes to and by those accounts',
    how: 'Who created or changed them, and what they changed.',
  },
}

export const iocChecksFor = (types) => [
  'SignIns',
  ...(types.includes('IP') || types.includes('Range') ? ['AuditLog'] : []),
  ...(types.includes('AppId') || types.includes('AppName')
    ? ['AppInstalled', 'AppCredentials', 'AppChanges', 'AppActivity']
    : []),
  ...(types.includes('UserName') ? ['Accounts', 'AccountActivity'] : []),
]

// The same sorting the backend does, so the form can say what was recognised before it is sent.
export const indicatorType = (entry) => {
  const value = cleanIndicator(entry)
    .replaceAll('[.]', '.')
    .replaceAll('(.)', '.')
    .replaceAll('[:]', ':')
  if (/^app ?name\s*[:=]/i.test(value)) return 'AppName'
  if (/^user ?name\s*[:=]/i.test(value)) return 'UserName'
  if (/^(\d{1,3}\.){3}\d{1,3}\/\d{1,2}$/.test(value)) return 'Range'
  if (/^(\d{1,3}\.){3}\d{1,3}$/.test(value)) return 'IP'
  if (/^[0-9a-f:]+$/i.test(value) && value.split(':').length > 2) return 'IP'
  if (/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value)) return 'AppId'
  return 'UserAgent'
}

const typeNames = [
  ['IP', 'IP address', 'IP addresses'],
  ['Range', 'IP range', 'IP ranges'],
  ['UserAgent', 'user agent', 'user agents'],
  ['AppId', 'app id', 'app ids'],
  ['AppName', 'app name', 'app names'],
  ['UserName', 'user name', 'user names'],
]

// "12 IP addresses, 15 IP ranges, 1 user agent, 1 app id"
export const summariseIndicators = (types) =>
  typeNames
    .map(([type, one, many]) => {
      const count = types.filter((entry) => entry === type).length
      return count === 0 ? null : `${count} ${count === 1 ? one : many}`
    })
    .filter(Boolean)
    .join(', ')
