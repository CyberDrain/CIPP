import { useEffect, useSyncExternalStore } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { ApiGetCall } from '../../api/ApiCall'
import { CippQueueTracker } from '../CippTable/CippQueueTracker'

// The baseline run the tracker follows. Kept outside the component so it survives a tenant
// switch remount and moving between the baseline tabs; released when the run ends.
let trackedRun = null
const trackedRunListeners = new Set()
const setTrackedRun = (queueId) => {
  trackedRun = queueId
  trackedRunListeners.forEach((listener) => listener())
}
const subscribeTrackedRun = (listener) => {
  trackedRunListeners.add(listener)
  return () => trackedRunListeners.delete(listener)
}

/** onSuccess handler for an ExecBaselineRun action: follow the run it started. */
export const trackBaselineRun = (result) => {
  if (result?.Metadata?.QueueId) setTrackedRun(result.Metadata.QueueId)
}

/**
 * Live progress of the baseline run this session last started. After a reload it picks up a
 * baseline run of the caller's that is still going (only those are Cancellable), found by the
 * name Start-CIPPBaselineOrchestrator gives its queue entry.
 */
export const CippBaselineRunTracker = () => {
  const queryClient = useQueryClient()
  const trackedQueueId = useSyncExternalStore(
    subscribeTrackedRun,
    () => trackedRun,
    () => null
  )
  const baselineQueues = ApiGetCall({
    url: '/api/ListCippQueue',
    queryKey: 'CippQueue-own',
    staleTime: 0,
  })
  const ownRunningQueueId = [baselineQueues.data]
    .flat()
    .find(
      (queue) =>
        queue?.Cancellable && String(queue.Name).startsWith('Baseline ')
    )?.QueueId
  // Held until the tracker itself sees the run end, so a list refresh cannot withdraw it early.
  useEffect(() => {
    if (ownRunningQueueId && !trackedRun) setTrackedRun(ownRunningQueueId)
  }, [ownRunningQueueId])

  return (
    <CippQueueTracker
      queueId={trackedQueueId}
      queryKey="BaselineRun"
      title="Baseline Run"
      onQueueComplete={() => {
        if (trackedRun === trackedQueueId) setTrackedRun(null)
        queryClient.invalidateQueries({
          predicate: (query) =>
            ['ListBaseline', 'CippQueue-own'].some((key) =>
              String(query.queryKey?.[0]).startsWith(key)
            ),
        })
      }}
    />
  )
}
