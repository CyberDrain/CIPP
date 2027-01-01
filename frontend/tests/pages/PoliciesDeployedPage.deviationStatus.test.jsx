import React from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { api, getResult } from '../mocks/api-call'

const tables = vi.hoisted(() => ({ current: {} }))
vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
vi.mock('next/router', () => ({
  useRouter: () => ({
    query: { templateId: 'drift-1', tenantFilter: 'contoso.com' },
    pathname: '/tenant/manage/policies-deployed',
    replace: vi.fn(),
  }),
}))
vi.mock('../../src/layouts/index', () => ({ Layout: ({ children }) => children }))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippDriftManagementActions', () => ({
  createDriftManagementActions: () => [],
}))
vi.mock('../../src/components/CippComponents/CippAutocomplete', () => ({
  CippAutoComplete: () => null,
}))
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ title, data }) => {
    tables.current[title] = data
    return null
  },
}))

import Page from '../../src/pages/tenant/manage/policies-deployed.jsx'

const template = {
  GUID: 'drift-1',
  type: 'drift',
  standards: {
    EnablePronouns: { action: [{ value: 'Report' }] },
    DisableGuests: { action: [{ value: 'Report' }] },
    IntuneTemplate: [
      { TemplateList: { value: 'intune-1', label: 'Config refresh' } },
      { TemplateList: { value: 'intune-2', label: 'Never compared' } },
    ],
    ConditionalAccessTemplate: [
      { TemplateList: { value: 'ca-1', label: 'Require MFA' } },
      { TemplateList: { value: 'ca-2', label: 'Block legacy' } },
    ],
  },
}

// Invoke-ListStandardsCompare: an item that differs has no Value
const differs = {
  Value: null,
  LastRefresh: '2026-12-29T02:00:00Z',
  CurrentValue: { Differences: 'Policy is missing from this tenant.' },
  ExpectedValue: { Differences: [] },
}

// Get-CIPPDrift: one row per drift template, with the deviations inside it
const driftRow = (standardId, statuses, tenantFilter = 'contoso.com') => ({
  tenantFilter,
  standardName: 'My drift template',
  standardId,
  allDeviations: Object.entries(statuses).map(([standardName, Status]) => ({
    standardName,
    standardDisplayName: null,
    state: 'current',
    Status,
  })),
})

const render = (comparison, drift, standards = template.standards) => {
  const results = {
    '/api/listStandardTemplates': getResult({ data: [{ ...template, standards }] }),
    '/api/ListStandardsCompare': getResult({ data: [{ tenantFilter: 'contoso.com', ...comparison }] }),
    '/api/listTenantDrift': getResult({ data: drift }),
  }
  const none = getResult({ data: [] })
  api.get = ({ url }) => results[url] ?? none
  renderWithProviders(<Page />)
  const statuses = {}
  tables.current['Security Standards'].forEach((row) => (statuses[row.standardKey] = row.status))
  ;['Intune Templates', 'Conditional Access Templates'].forEach((title) =>
    tables.current[title].forEach((row) => (statuses[row.templateValue] = row.status))
  )
  return statuses
}

describe('Policies and Settings Deployed - deviation status', () => {
  beforeEach(() => {
    tables.current = {}
  })

  it('shows the review status of a deviation that was accepted or denied', () => {
    const statuses = render(
      {
        'standards.EnablePronouns': differs,
        'standards.DisableGuests': differs,
        'standards.IntuneTemplate.intune-1': differs,
        'standards.ConditionalAccessTemplate.ca-1': differs,
        'standards.ConditionalAccessTemplate.ca-2': { ...differs, Value: true },
      },
      [
        driftRow('drift-1', {
          'standards.EnablePronouns': 'CustomerSpecific',
          'standards.DisableGuests': 'New',
          'standards.IntuneTemplate.intune-1': 'DeniedRemediate',
          'standards.IntuneTemplate.intune-2': 'New',
          'standards.ConditionalAccessTemplate.ca-1': 'Accepted',
        }),
      ]
    )

    expect(statuses).toEqual({
      EnablePronouns: 'Deviation - CustomerSpecific',
      DisableGuests: 'Deviation - New',
      'intune-1': 'Deviation - DeniedRemediate',
      'intune-2': 'Not Configured',
      'ca-1': 'Deviation - Accepted',
      'ca-2': 'Deployed',
    })
  })

  it('shows the review status over Not Deployed and Not Configured', () => {
    const notDeployed = { ...differs, Value: false }
    const statuses = render(
      { 'standards.EnablePronouns': notDeployed, 'standards.DisableGuests': notDeployed },
      [
        driftRow('drift-1', {
          'standards.EnablePronouns': 'Accepted',
          'standards.DisableGuests': 'New',
          'standards.IntuneTemplate.intune-1': 'Accepted',
        }),
      ]
    )

    expect(statuses.EnablePronouns).toBe('Deviation - Accepted')
    expect(statuses.DisableGuests).toBe('Not Deployed')
    expect(statuses['intune-1']).toBe('Deviation - Accepted')
    expect(statuses['intune-2']).toBe('Not Configured')
  })

  it('does not borrow a status from a longer standard name, another template or another tenant', () => {
    const statuses = render(
      { 'standards.EnablePronouns': differs, 'standards.DisableGuests': differs },
      [
        driftRow('drift-1', { 'standards.DisableGuestsExtra': 'Accepted' }),
        driftRow('drift-2', { 'standards.EnablePronouns': 'Accepted' }),
        driftRow('drift-1', { 'standards.EnablePronouns': 'Accepted' }, 'fabrikam.com'),
      ]
    )

    expect(statuses.DisableGuests).toBe('Deviation - New')
    expect(statuses.EnablePronouns).toBe('Deviation - New')
  })

  it('shows the status of each quarantine policy and reusable setting', () => {
    const deployed = { ...differs, CurrentValue: { ok: true }, ExpectedValue: { ok: true } }
    const policy = (name) => ({ displayName: { label: name, value: name } })
    const statuses = render(
      {
        'standards.QuarantineTemplate.Release allowed': deployed,
        'standards.QuarantineTemplate.Ask first': differs,
        'standards.QuarantineTemplate.#1': differs,
        'standards.ReusableSettingsTemplate.reusable-1': deployed,
        'standards.ReusableSettingsTemplate.reusable-2': differs,
      },
      // Get-CIPPDrift keeps the quarantine policy name hex encoded: 2331 is #1
      [driftRow('drift-1', { 'standards.QuarantineTemplate.2331': 'Accepted' })],
      {
        QuarantineTemplate: ['Release allowed', 'Ask first', '#1', 'Never compared'].map(policy),
        ReusableSettingsTemplate: [
          null,
          {
            TemplateList: [
              { value: 'reusable-1', label: 'Office addresses' },
              { value: 'reusable-2', label: 'Printer addresses' },
            ],
          },
        ],
      }
    )

    expect(statuses).toEqual({
      'QuarantineTemplate.Release allowed': 'Deployed',
      'QuarantineTemplate.Ask first': 'Deviation - New',
      'QuarantineTemplate.#1': 'Deviation - Accepted',
      'QuarantineTemplate.Never compared': 'Not Configured',
      'ReusableSettingsTemplate.reusable-1': 'Deployed',
      'ReusableSettingsTemplate.reusable-2': 'Deviation - New',
    })
  })
})
