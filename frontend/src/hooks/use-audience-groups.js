import { useCallback, useMemo } from 'react'
import { ApiGetCall } from '../api/ApiCall'
import { tenantScope } from '../utils/tenant-selection'

// The groups audiences manage in the selected tenant (or every tenant), from ListAudienceTargets.
// byGroupId marks a group as audience-managed wherever groups are listed; byAudienceId finds an
// audience's groups. Group ids are unique across tenants, so one map serves a multi-tenant list.
export const useAudienceGroups = (tenant, { enabled = true } = {}) => {
  const request = ApiGetCall({
    url: '/api/ListAudienceTargets',
    data: tenantScope(tenant),
    queryKey: `ListAudienceTargets-${tenant}`,
    waiting: enabled && Boolean(tenant),
  })
  const rows = Array.isArray(request.data) ? request.data : null
  const { byGroupId, byAudienceId } = useMemo(() => {
    const groups = new Map()
    const audiences = new Map()
    for (const row of rows ?? []) {
      groups.set(String(row.GroupId).toLowerCase(), row)
      audiences.set(row.AudienceId, [
        ...(audiences.get(row.AudienceId) ?? []),
        row,
      ])
    }
    return { byGroupId: groups, byAudienceId: audiences }
  }, [rows])

  // Adds the managing audience's name to each group row.
  const markGroups = useCallback(
    (groups) =>
      byGroupId.size === 0
        ? groups
        : groups.map((group) => {
            const target = byGroupId.get(String(group.id).toLowerCase())
            return target ? { ...group, audience: target.Audience } : group
          }),
    [byGroupId]
  )

  return {
    byGroupId,
    byAudienceId,
    markGroups,
    // Done, whether or not it worked: a failed lookup only leaves groups unmarked.
    settled: !enabled || !tenant || !request.isLoading,
  }
}
