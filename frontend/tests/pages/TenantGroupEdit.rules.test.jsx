import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { render, waitFor } from '@testing-library/react'

const captured = vi.hoisted(() => ({ formControl: null, response: null }))

vi.mock('../../src/api/ApiCall', () => ({
  ApiGetCall: () => captured.response,
}))
vi.mock('../../src/components/CippFormPages/CippFormPage', () => ({
  default: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippAddEditTenantGroups', () => ({
  default: ({ formControl }) => {
    captured.formControl = formControl
    return null
  },
}))
vi.mock('../../src/components/CippComponents/CippCustomVariables', () => ({
  default: () => null,
}))

import router from 'next/router'
import Page from '../../src/pages/tenant/administration/tenants/groups/edit.jsx'

const intune = { label: 'Intune', value: 'INTUNE_A' }
const entra = { label: 'Entra ID P1', value: 'AAD_PREMIUM' }

const loadRule = async (operator, value) => {
  // one object for every render, as react-query hands back
  captured.response = {
    isSuccess: true,
    data: {
      Results: [
        {
          Name: 'Group',
          GroupType: 'dynamic',
          DynamicRules: [{ property: 'availableServicePlan', operator, value }],
        },
      ],
    },
  }
  render(<Page />)
  await waitFor(() =>
    expect(
      captured.formControl.getValues('dynamicRules.0.property.value')
    ).toBe('availableServicePlan')
  )
  return captured.formControl.getValues('dynamicRules.0')
}

describe('Tenant group edit: stored Equals/Not Equals rules', () => {
  beforeEach(() => {
    captured.formControl = null
    router.query = { id: 'g1' }
  })

  it.each([
    ['eq', 'in', 'In'],
    ['ne', 'notIn', 'Not In'],
  ])(
    'shows %s with several values as %s with all of them',
    async (stored, operator, label) => {
      const rule = await loadRule(stored, [intune, entra])
      expect(rule.operator).toEqual({ label, value: operator })
      expect(rule.value.map((v) => v.value)).toEqual([
        'INTUNE_A',
        'AAD_PREMIUM',
      ])
    }
  )

  it('keeps eq with one value as Equals with that value', async () => {
    const rule = await loadRule('eq', [intune])
    expect(rule.operator).toEqual({ label: 'Equals', value: 'eq' })
    expect(rule.value.value).toBe('INTUNE_A')
  })
})
