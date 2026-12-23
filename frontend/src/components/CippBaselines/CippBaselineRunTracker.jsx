import { useEffect, useSyncExternalStore } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { ApiGetCall } from '../../api/ApiCall'
import { CippQueueTracker } from '../CippTable/CippQueueTracker'
import { CippMultiQueueTracker } from '../CippComponents/CippMultiQueueTracker'

// The baseline runs the tracker follows. Kept outside the component so they survive a tenant
// switch remount and moving between the baseline tabs. A bulk action sends one request per tenant,
// one after another, so a set only starts when an action is submitted: a run that finishes before
// the later requests return must not end the set they belong to.
let tracked = { ids: [], done: true }
const trackedListeners = new Set()
const setTracked = (next) => {
  tracked = next
  trackedListeners.forEach((listener) => listener())
}
const subscribeTracked = (listener) => {
  trackedListeners.add(listener)
  return () => trackedListeners.delete(listener)
}
const followRun = (queueId) => {
  if (!tracked.ids.includes(queueId))
    setTracked({ ids: [...tracked.ids, queueId], done: false })
}

/**
 * Spread into every ExecBaselineRun action: follows the runs it starts. Runs started while
 * earlier ones are still going join their set.
 */
export const baselineRunTracking = {
  onStart: () => {
    if (tracked.done) setTracked({ ids: [], done: false })
  },
  onSuccess: (result) => {
    if (result?.Metadata?.QueueId) followRun(result.Metadata.QueueId)
  },
}

/**
 * Live progress of the baseline runs this session last started. After a reload it picks up a
 * baseline run of the caller's that is still going (only those are Cancellable), found by the
 * name Start-CIPPBaselineOrchestrator gives its queue entry.
 */
export const CippBaselineRunTracker = () => {
  const queryClient = useQueryClient()
  const { ids } = useSyncExternalStore(
    subscribeTracked,
    () => tracked,
    () => tracked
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
  // Held until the tracker itself sees the runs end, so a list refresh cannot withdraw them early.
  useEffect(() => {
    if (ownRunningQueueId && (tracked.done || tracked.ids.length === 0)) {
      setTracked({ ids: [ownRunningQueueId], done: false })
    }
  }, [ownRunningQueueId])

  const onComplete = () => {
    setTracked({ ...tracked, done: true })
    queryClient.invalidateQueries({
      predicate: (query) =>
        ['ListBaseline', 'CippQueue-own'].some((key) =>
          String(query.queryKey?.[0]).startsWith(key)
        ),
    })
  }

  if (ids.length > 1) {
    return (
      <CippMultiQueueTracker
        queueIds={ids}
        label="Baseline runs"
        title="Baseline Runs"
        unit="run"
        onComplete={onComplete}
      />
    )
  }
  return (
    <CippQueueTracker
      queueId={ids[0] ?? null}
      queryKey="BaselineRun"
      title="Baseline Run"
      onQueueComplete={onComplete}
    />
  )
}
