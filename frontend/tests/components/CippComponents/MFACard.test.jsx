import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { renderWithProviders } from '../../test-utils'

vi.mock('next/router', () => ({
  useRouter: () => ({ push: vi.fn(), query: {} }),
}))

// The chart itself is covered by CippSankey.test.jsx; capture what the card hands it.
const captured = vi.hoisted(() => ({ data: null }))
vi.mock('../../../src/components/CippComponents/CippSankey', () => ({
  CippSankey: ({ data }) => {
    captured.data = data
    return null
  },
}))

import { MFACard } from '../../../src/components/CippComponents/MFACard'
import { AuthMethodCard } from '../../../src/components/CippComponents/AuthMethodCard'

const user = (overrides) => ({
  AccountEnabled: true,
  MFARegistration: false,
  CoveredByCA: 'Not Enforced',
  CoveredBySD: false,
  PerUser: 'disabled',
  ...overrides,
})

const linkValue = (source, target) =>
  captured.data.links.find((l) => l.source === source && l.target === target)?.value

describe('MFACard enforcement buckets', () => {
  // "CA policies not available" and a null security-defaults state mean the enforcement could
  // not be read. Counting those users under "No enforcement" states a gap nobody measured.
  it('puts users whose enforcement could not be read under Unknown', () => {
    renderWithProviders(
      <MFACard
        isLoading={false}
        data={[
          user({ MFARegistration: true, CoveredByCA: 'CA policies not available: Forbidden' }),
          user({ CoveredByCA: 'Unknown - external tenant lookup failed' }),
          user({ CoveredBySD: null }),
          user({}),
          user({ MFARegistration: true, CoveredByCA: 'Enforced - All Apps', CoveredBySD: null }),
        ]}
      />
    )

    expect(linkValue('MFA registered', 'Unknown')).toBe(1)
    expect(linkValue('Not registered', 'Unknown')).toBe(2)
    expect(linkValue('Not registered', 'No enforcement')).toBe(1)
    expect(linkValue('MFA registered', 'CA policy')).toBe(1)
    expect(linkValue('MFA registered', 'No enforcement')).toBeUndefined()
    expect(captured.data.nodes.map((n) => n.id)).toContain('Unknown')
  })

  it('keeps a readable, unenforced tenant under No enforcement', () => {
    renderWithProviders(
      <MFACard
        isLoading={false}
        data={[
          user({ CoveredByCA: 'Not Enforced - needs Entra ID P1' }),
          user({ MFARegistration: true }),
        ]}
      />
    )

    expect(linkValue('Not registered', 'No enforcement')).toBe(1)
    expect(linkValue('MFA registered', 'No enforcement')).toBe(1)
    expect(linkValue('Not registered', 'Unknown')).toBeUndefined()
  })
})

// Without Entra ID P1 the registration report is refused, so registration is unknown, not missing.
describe('tenant without Entra ID P1', () => {
  const tenant = [
    user({ MFARegistration: null, CoveredByCA: 'Not Enforced - needs Entra ID P1', CoveredBySD: true }),
    user({ MFARegistration: null, CoveredByCA: 'Not Enforced - needs Entra ID P1' }),
  ]

  it('MFACard reports registration as not reported and keeps the enforcement split', () => {
    const { getByText } = renderWithProviders(<MFACard isLoading={false} data={tenant} />)

    expect(linkValue('Enabled users', 'Not reported')).toBe(2)
    expect(linkValue('Enabled users', 'Not registered')).toBeUndefined()
    expect(linkValue('Not reported', 'Security defaults')).toBe(1)
    expect(linkValue('Not reported', 'No enforcement')).toBe(1)
    getByText('MFA registration needs Microsoft Entra ID P1.')
  })

  it('AuthMethodCard shows a licence note instead of a chart', () => {
    captured.data = null
    const { getByText } = renderWithProviders(<AuthMethodCard isLoading={false} data={tenant} />)

    expect(captured.data).toBeNull()
    getByText('Needs Microsoft Entra ID P1')
  })

  const secureScore = { usersRegistered: 2, usersTotal: 37, adminsRegistered: 1, adminsTotal: 1 }

  it('MFACard shows the Secure Score registration count', () => {
    const { getByText } = renderWithProviders(
      <MFACard isLoading={false} data={tenant} secureScore={secureScore} />
    )

    expect(linkValue('Enabled users', 'Not reported')).toBe(2)
    getByText('2 of 37 users registered for MFA (Secure Score).')
  })

  it('AuthMethodCard shows the Secure Score user and admin counts', () => {
    captured.data = null
    const { getByText } = renderWithProviders(
      <AuthMethodCard isLoading={false} data={tenant} secureScore={secureScore} />
    )

    expect(captured.data).toBeNull()
    getByText(
      '2 of 37 users and 1 of 1 admins registered (Secure Score). Method details need Entra ID P1.'
    )
  })

  it('ignores Secure Score counts when the registration report is available', () => {
    const { getByText } = renderWithProviders(
      <MFACard isLoading={false} data={[user({ MFARegistration: true })]} secureScore={secureScore} />
    )

    getByText(/100.0% of enabled users have registered MFA methods/)
  })
})

// Per-user MFA "enforced" only means the user is made to register at next sign-in. Counting it as
// registration reported 99.6% MFA coverage on a tenant where almost nobody had a method.
describe('per-user MFA is enforcement, not registration', () => {
  const tenant = [
    user({ PerUser: 'enforced' }),
    user({ PerUser: 'enforced' }),
    user({
      PerUser: 'enforced',
      MFARegistration: true,
      MFAMethods: ['microsoftAuthenticatorPush'],
    }),
    user({ PerUser: 'enforced', MFARegistration: null, MFAMethods: [] }),
  ]

  it('MFACard puts unregistered per-user users under Not registered', () => {
    renderWithProviders(<MFACard isLoading={false} data={tenant} />)

    expect(linkValue('Enabled users', 'MFA registered')).toBe(1)
    expect(linkValue('Enabled users', 'Not registered')).toBe(2)
    expect(linkValue('Enabled users', 'Not reported')).toBe(1)
    expect(linkValue('Not registered', 'Per-user MFA')).toBe(2)
    expect(linkValue('Not reported', 'Per-user MFA')).toBe(1)
  })

  it('AuthMethodCard counts unregistered per-user users as single factor', () => {
    renderWithProviders(<AuthMethodCard isLoading={false} data={tenant} />)

    expect(linkValue('Users', 'Single factor')).toBe(2)
    expect(linkValue('Users', 'Not reported')).toBe(1)
    expect(linkValue('Users', 'Phishable')).toBe(1)
  })
})
