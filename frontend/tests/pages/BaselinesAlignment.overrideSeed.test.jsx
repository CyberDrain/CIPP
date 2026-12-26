// "Create Tenant Override" must open with what the baseline configures: a field that holds a
// custom variable shows the variable, so saving does not replace it with this tenant's value.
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

const catalogResult = getResult({
  data: [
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
