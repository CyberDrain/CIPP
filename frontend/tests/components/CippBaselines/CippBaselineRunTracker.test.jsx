import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { act, screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
// The trackers stand in as their props: which runs are followed, and a handle to finish them.
const finish = { current: null }
vi.mock('../../../src/components/CippTable/CippQueueTracker', () => ({
  CippQueueTracker: ({ queueId, onQueueComplete }) => {
    finish.current = onQueueComplete
    return <div>single:{queueId ?? 'none'}</div>
  },
}))
vi.mock('../../../src/components/CippComponents/CippMultiQueueTracker', () => ({
  CippMultiQueueTracker: ({ queueIds, onComplete }) => {
    finish.current = onComplete
    return <div>multi:{queueIds.join(',')}</div>
  },
}))
import { api, getResult } from '../../mocks/api-call'
import {
  CippBaselineRunTracker,
  baselineRunTracking,
} from '../../../src/components/CippBaselines/CippBaselineRunTracker'

const started = (id) =>
  act(() => baselineRunTracking.onSuccess({ Metadata: { QueueId: id } }))

describe('CippBaselineRunTracker', () => {
  it('follows every run of a bulk action, even one that finishes before the rest have started', () => {
    api.get = getResult({ data: [] })
    renderWithProviders(<CippBaselineRunTracker />)

    act(() => baselineRunTracking.onStart())
    started('q1')
    expect(screen.getByText('single:q1')).toBeInTheDocument()
    act(() => finish.current())
    started('q2')
    started('q3')
    expect(screen.getByText('multi:q1,q2,q3')).toBeInTheDocument()

    // The next action after the whole set has finished starts a new set.
    act(() => finish.current())
    act(() => baselineRunTracking.onStart())
    started('q4')
    expect(screen.getByText('single:q4')).toBeInTheDocument()

    // An action started while runs are still going joins them.
    act(() => baselineRunTracking.onStart())
    started('q5')
    expect(screen.getByText('multi:q4,q5')).toBeInTheDocument()
  })
})
