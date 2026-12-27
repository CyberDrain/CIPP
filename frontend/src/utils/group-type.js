// Graph group objects (e.g. from memberOf) carry no groupType. These are the values ListGroups
// returns as groupType, and the ones the Edit Group page and API match on.
export const getGroupType = (group) => {
  if (group?.groupTypes?.includes('Unified')) return 'Microsoft 365'
  if (group?.mailEnabled) return group.securityEnabled ? 'Mail-Enabled Security' : 'Distribution List'
  return 'Security'
}
