import React from 'react'
import { screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import { api, getResult } from '../../mocks/api-call'

// the tables are stubbed to their rows: MRT renders no cells in jsdom
const calls = vi.hoisted(() => ({ get: [] }))
vi.mock('../../../src/api/ApiCall', async () => {
  const mock = (await import('../../mocks/api-call')).apiCallMock()
  return {
    ...mock,
    ApiGetCall: (opts) => {
      calls.get.push(opts)
      return mock.ApiGetCall(opts)
    },
  }
})
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ title, data }) => (
    <div>
      {title}
      {(data ?? []).map((row, index) => (
        <div key={index}>{row.Details ?? row.resultText}</div>
      ))}
    </div>
  ),
}))

import { CippAccountMonitorDetection } from '../../../src/components/CippComponents/CippAccountMonitorDetection'

const evidence = getResult({
  data: [
    {
      Finding: 'Sign-in too far from the previous one',
      EventDateTime: '2026-12-10T09:00:00.0000000Z',
      Address: '192.0.2.9',
      Country: 'SG',
      Network: '64520',
      Details: '10500 km from 203.0.113.5 (NL) in 60 minutes',
    },
  ],
})
const idle = getResult({ isSuccess: false })
const detection = (overrides = {}) => ({
  Tenant: 'contoso.com',
  UserPrincipalName: 'adele@contoso.com',
  UserId: 'u1',
  Level: 'High',
  Score: 9,
  Start: 1796893200,
  LastFlagged: '2026-12-10T10:00:00.0000000Z',
  Levels: { Low: 3, Medium: 6, High: 9, Critical: 13 },
  Findings: [
    {
      Rule: 'SessionReuse',
      Label: 'The same session was used from two networks or countries',
      Weight: 5,
      Count: 2,
      Learning: false,
    },
    {
      Rule: 'RiskyAddress',
      Label: 'Sign-in from a proxy, hosting provider or blocked address',
      Weight: 3,
      Count: 1,
      Learning: false,
    },
  ],
  CaseId: 'case-1',
  Remediated: true,
  Remediation: [
    {
      At: '2026-12-10T10:00:00Z',
      By: 'Account Monitoring',
      Actions: ['RevokeSessions'],
      Results: [
        {
          Action: 'RevokeSessions',
          state: 'success',
          resultText: 'Revoked sessions',
        },
      ],
    },
  ],
  ...overrides,
})
const open = (row) =>
  renderWithProviders(<CippAccountMonitorDetection row={row} />)

beforeEach(() => {
  calls.get.length = 0
  api.get = (opts) =>
    opts?.url === '/api/ListAccountMonitorFindings' ? evidence : idle
})

describe('Account Monitoring detection panel', () => {
  it('shows the level, why the account was flagged and where it came from', () => {
    open(detection())

    expect(screen.getByText('High · 9')).toBeInTheDocument()
    expect(screen.getByText('+5')).toBeInTheDocument()
    expect(
      screen.getByText(
        'The same session was used from two networks or countries'
      )
    ).toBeInTheDocument()
    expect(
      screen.getByText('10500 km from 203.0.113.5 (NL) in 60 minutes')
    ).toBeInTheDocument()
    expect(
      screen.getByText(/Nobody at CyberDrain reviews flagged accounts/)
    ).toBeInTheDocument()
  })

  it('asks for the findings of this account and detection only', () => {
    open(detection())

    const call = calls.get.find(
      (opts) => opts.url === '/api/ListAccountMonitorFindings'
    )
    expect(call.data).toEqual({
      tenantFilter: 'contoso.com',
      userPrincipalName: 'adele@contoso.com',
      start: 1796893200,
      InvalidateCIPPCache: true,
    })
    expect(call.queryKey).toBe(
      'ListAccountMonitorFindings-contoso.com-adele@contoso.com-1796893200-2026-12-10T10:00:00.0000000Z'
    )
  })

  it('shows the remediation CIPP ran and that a case was started', () => {
    open(detection())

    expect(screen.getByText('Remediation taken')).toBeInTheDocument()
    expect(screen.getByText('Revoked sessions')).toBeInTheDocument()
    expect(
      screen.getByText(/Started a BEC investigation for this account/)
    ).toBeInTheDocument()
    expect(
      screen.getByText(/Ran automatic remediation, listed below/)
    ).toBeInTheDocument()
  })

  it('says when no case was started and nothing ran', () => {
    open(detection({ CaseId: '', Remediated: false, Remediation: [] }))

    expect(screen.queryByText('Remediation taken')).not.toBeInTheDocument()
    expect(
      screen.getByText(/No BEC investigation was started/)
    ).toBeInTheDocument()
    expect(screen.getByText(/No automatic remediation ran/)).toBeInTheDocument()
  })

  it('shows a finding still being learned as adding no points, and says why', () => {
    const row = detection()
    row.Findings[1].Learning = true
    open(row)

    expect(screen.getByText('+0')).toBeInTheDocument()
    expect(
      screen.getByText(/still learning what is normal for this account/)
    ).toBeInTheDocument()
  })
})
