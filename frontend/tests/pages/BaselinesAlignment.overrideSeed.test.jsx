// "Create Tenant Override" must open with what the baseline configures: a field that holds a
// custom variable shows the variable, so saving does not replace it with this tenant's value.
import fs from 'node:fs'
import path from 'node:path'
import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { LocalizationProvider } from '@mui/x-date-pickers/LocalizationProvider'
import { AdapterDateFns } from '@mui/x-date-pickers/AdapterDateFns'
import { renderWithProviders, settingsWith } from '../test-utils'

const tables = vi.hoisted(() => ({ actions: null }))
vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => {
    if (
      props.actions?.some((action) => action.label === 'Create Tenant Override')
    )
      tables.actions = props.actions
    return null
  },
}))
vi.mock('../../src/hooks/use-custom-variables', () => ({
  useCustomVariableOptions: () => ({
    options: [{ label: '%flag%', value: '%flag%', variableType: 'boolean' }],
    isLoading: false,
    isError: false,
  }),
}))
import { api, getResult } from '../mocks/api-call'

import Page from '../../src/pages/tenant/baselines/alignment/index.jsx'

const definition = (file) =>
  JSON.parse(
    fs.readFileSync(
      path.resolve(
        __dirname,
        '../../../backend/Config/BaselineStandards',
        file
      ),
      'utf8'
    )
  )

const catalogResult = getResult({
  data: [
    definition('Exchange Standards/MailboxRecipientLimits.json'),
    definition('Teams Standards/TeamsExternalAccessPolicy.json'),
    definition('SharePoint Standards/SPBlockCopilotSiteIndexing.json'),
    definition('Templates/IntuneTemplate.json'),
    {
      name: 'Prepared',
      variables: {
        paths: { type: 'textField', label: 'Excluded Paths' },
        processes: { type: 'textField', label: 'Excluded Processes' },
        enabled: { type: 'switch', label: 'Feature enabled' },
        domains: {
          type: 'autoComplete',
          label: 'Domains',
          multiple: true,
          creatable: true,
        },
      },
    },
    {
      name: 'Declarative',
      expected: { preferredLanguage: '%Language%' },
      variables: { Language: { type: 'textField', label: 'Language' } },
    },
  ],
})
const otherResult = getResult({ data: [] })
const tenantResult = getResult({
  data: { rows: [], stageStates: [], summary: {} },
})
api.get = (opts) => {
  if (opts?.url === '/api/ListBaselineStandards') return catalogResult
  if (opts?.url === '/api/ListBaselineAlignment' && opts?.data?.tenantFilter)
    return tenantResult
  return otherResult
}

const row = (standardName, expectedValue, value, configured) => ({
  standardName,
  tenantFilter: 'contoso.com',
  sourceTemplate: 'Silver',
  expectedValue,
  inheritance: [{ templateName: 'Silver', value, configured, effective: true }],
})

const openOverride = async (overrideRow) => {
  renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })
  await waitFor(() => expect(tables.actions).not.toBeNull())
  const create = tables.actions.find(
    (action) => action.label === 'Create Tenant Override'
  )
  const form = { current: null }
  const Body = () => {
    const formHook = useForm({ mode: 'onChange' })
    form.current = formHook
    return create.children({ formHook, row: overrideRow })
  }
  renderWithProviders(
    <LocalizationProvider dateAdapter={AdapterDateFns}>
      <Body />
    </LocalizationProvider>
  )
  return form
}

const resolved = {
  paths: 'C:\\Shared,D:\\LOB',
  processes: 'shared.exe',
  enabled: true,
  domains: ['a.com', 'b.com'],
}

describe('Create Tenant Override form', () => {
  it('shows each variable as the baseline configures it, and the other fields as applied', async () => {
    const form = await openOverride(
      row('Prepared', { policyExists: true }, resolved, {
        paths: 'C:\\Shared,%defenderpaths%',
        enabled: '%flag%',
        domains: ['%domains%'],
      })
    )

    expect(
      await screen.findByRole('textbox', { name: 'Excluded Paths' })
    ).toHaveValue('C:\\Shared,%defenderpaths%')
    expect(
      screen.getByRole('textbox', { name: 'Excluded Processes' })
    ).toHaveValue('shared.exe')
    expect(
      screen.getByRole('combobox', { name: 'Feature enabled' })
    ).toHaveValue('%flag%')
    expect(
      screen.getByRole('button', { name: '%domains%' })
    ).toBeInTheDocument()
    await waitFor(() => {
      const values = form.current.getValues('variables')
      expect(values.paths).toBe('C:\\Shared,%defenderpaths%')
      expect(values.processes).toBe('shared.exe')
      expect(values.enabled?.value ?? values.enabled).toBe('%flag%')
      expect(values.domains.map((entry) => entry.value ?? entry)).toEqual([
        '%domains%',
      ])
    })
  }, 30000)

  it('keeps inbound Teams access visible and set when the parent switch uses a variable', async () => {
    const applied = {
      EnableTeamsConsumerAccess: true,
      EnableTeamsConsumerInbound: true,
    }
    const form = await openOverride(
      row('TeamsExternalAccessPolicy', applied, applied, {
        EnableTeamsConsumerAccess: '%flag%',
      })
    )

    expect(
      await screen.findByRole('switch', {
        name: 'Allow unmanaged Teams users to initiate contact',
      })
    ).toBeChecked()
    expect(form.current.getValues('variables.EnableTeamsConsumerInbound')).toBe(
      true
    )
  }, 30000)

  it('shows the site pattern when a variable turns off blocking all sites', async () => {
    await openOverride(
      row(
        'SPBlockCopilotSiteIndexing',
        { offenders: [] },
        { BlockAllSites: false, SiteNamePattern: 'HR-*' },
        { BlockAllSites: '%flag%' }
      )
    )

    expect(
      await screen.findByRole('textbox', {
        name: 'Only block sites with a name matching',
      })
    ).toHaveValue('HR-*')
  }, 30000)

  it('does the same where the form is filled from the expected value', async () => {
    await openOverride(
      row(
        'Declarative',
        { preferredLanguage: 'de-DE' },
        { preferredLanguage: 'de-DE' },
        { Language: '%language%' }
      )
    )

    expect(
      await screen.findByRole('textbox', { name: 'Language' })
    ).toHaveValue('%language%')
  }, 30000)

  it('opens with the applied values for a row written without configured settings', async () => {
    await openOverride(row('Prepared', { policyExists: true }, resolved))

    expect(
      await screen.findByRole('textbox', { name: 'Excluded Paths' })
    ).toHaveValue('C:\\Shared,D:\\LOB')
    expect(
      screen.getByRole('switch', { name: 'Feature enabled' })
    ).toBeChecked()
  }, 30000)
})

describe('Create Tenant Override form - settings the expected value does not name', () => {
  it('shows the baseline value, not the default, for a standard with its own hook', async () => {
    await openOverride(
      row(
        'MailboxRecipientLimits',
        { offenders: [], planIssues: [] },
        { RecipientLimit: 1000 }
      )
    )

    expect(
      await screen.findByRole('spinbutton', { name: 'Recipient Limit' })
    ).toHaveValue(1000)
  }, 30000)

  // The hook's expected value is the whole policy, so its displayName is the policy's name.
  it('keeps the template the baseline picked, not the name of the deployed policy', async () => {
    const form = await openOverride(
      row(
        'IntuneTemplate',
        { displayName: 'Name of the deployed policy' },
        { intuneTemplate: 'g-1' }
      )
    )

    await screen.findByRole('combobox', { name: 'Select Intune Template' })
    await waitFor(() => {
      const picked = form.current.getValues('variables.intuneTemplate')
      expect(picked?.value ?? picked).toBe('g-1')
    })
  }, 30000)

  // Licence-skipped and disabled rows store the settings as `variables`, with no `value`.
  it('reads the raw settings of a row that was never graded', async () => {
    await openOverride({
      ...row('MailboxRecipientLimits', null, undefined),
      inheritance: [
        {
          templateName: 'Silver',
          variables: { RecipientLimit: 750 },
          effective: true,
        },
      ],
    })

    expect(
      await screen.findByRole('spinbutton', { name: 'Recipient Limit' })
    ).toHaveValue(750)
  }, 30000)

  it('shows a switch stored as text, and a list of one that lost its array', async () => {
    await openOverride({
      ...row('Prepared', null, undefined),
      inheritance: [
        {
          templateName: 'Silver',
          variables: {
            enabled: 'false',
            domains: { label: 'a.com', value: 'a.com' },
          },
          effective: true,
        },
      ],
    })

    expect(
      await screen.findByRole('switch', { name: 'Feature enabled' })
    ).not.toBeChecked()
    expect(screen.getByRole('button', { name: 'a.com' })).toBeInTheDocument()
  }, 30000)
})
