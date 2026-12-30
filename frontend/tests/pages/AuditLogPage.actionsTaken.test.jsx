import React from 'react'
import { screen } from '@testing-library/react'
import { renderWithTheme } from '../test-utils'
import AuditLogPage from '../../src/pages/tenant/administration/audit-logs/log'

let saved

vi.mock('next/router', () => ({ useRouter: () => ({ query: { id: 'rec-1' }, back: vi.fn() }) }))
vi.mock('../../src/api/ApiCall', () => ({
  ApiGetCall: () => ({ isSuccess: true, data: { Results: [saved] } }),
}))
vi.mock('../../src/layouts/index', () => ({ Layout: ({ children }) => children }))
vi.mock('../../src/components/CippComponents/CippHead', () => ({ CippHead: () => null }))
vi.mock('../../src/components/CippComponents/CippGeoLocation', () => ({ default: () => null }))
vi.mock('../../src/components/CippComponents/CippAuditRecordView', () => ({
  CippAuditRecordView: () => null,
}))
vi.mock('../../src/components/CippComponents/CippAuditLogRuleCheck', () => ({
  CippAuditLogRuleCheck: () => null,
}))

const show = (ActionsTaken) => {
  saved = {
    Title: 'Alert',
    Tenant: 'contoso.com',
    Data: {
      RawData: { CIPPAction: JSON.stringify([{ label: 'Disable the user', value: 'disableUser' }]) },
      ActionsTaken,
    },
  }
  renderWithTheme(<AuditLogPage />)
}

describe('Audit log page: actions taken', () => {
  it.each([
    ['one result', 'Failed to set sign-in state', ['Failed to set sign-in state']],
    ['several results', ['Revoked sessions', 'Reset failed'], ['Revoked sessions', 'Reset failed']],
  ])('shows what happened instead of the configured action: %s', (_, stored, lines) => {
    show(stored)
    lines.forEach((line) => expect(screen.getByText(line)).toBeInTheDocument())
    expect(screen.queryByText('Disable the user')).not.toBeInTheDocument()
  })

  // Older logs saved nothing, or an object whose text can hold the new password.
  it.each([
    ['nothing', null],
    ['an object', [{ resultText: 'The new password is hunter2' }, 'Revoked sessions']],
  ])('keeps the configured action when the log saved %s', (_, stored) => {
    show(stored)
    expect(screen.getByText('Disable the user')).toBeInTheDocument()
    expect(screen.queryByText(/hunter2/)).not.toBeInTheDocument()
  })
})
