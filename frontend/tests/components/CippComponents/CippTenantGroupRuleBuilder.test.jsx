import React, { useEffect } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { act, render, screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'

// Each field renders as a stub exposing whether it takes several values
vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ name, multiple }) => (
    <div data-testid={name} data-multiple={String(multiple)} />
  ),
}))
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCallWithPagination: () => ({
    isSuccess: false,
    isFetching: false,
    data: undefined,
  }),
}))
vi.mock('../../../src/utils/get-cipp-tenant-group-options', () => ({
  getTenantGroupPropertyOptions: () => [],
  getTenantGroupOperatorOptions: () => [],
  getTenantGroupValueOptions: () => [],
  getTenantGroupsQuery: () => ({}),
}))

import CippTenantGroupRuleBuilder from '../../../src/components/CippComponents/CippTenantGroupRuleBuilder'

const plan = {
  label: 'Available Service Plan',
  value: 'availableServicePlan',
  type: 'servicePlan',
}
const op = (value) => ({ label: value, value })
const intune = { label: 'Intune', value: 'INTUNE_A' }
const entra = { label: 'Entra ID P1', value: 'AAD_PREMIUM' }

let form = null
const Harness = ({ rule }) => {
  const formControl = useForm({ defaultValues: { dynamicRules: [rule] } })
  useEffect(() => {
    form = formControl
  }, [formControl])
  return <CippTenantGroupRuleBuilder formControl={formControl} />
}

describe('CippTenantGroupRuleBuilder value picker', () => {
  beforeEach(() => {
    form = null
  })

  it.each([
    ['eq', 'false'],
    ['ne', 'false'],
    ['in', 'true'],
    ['notIn', 'true'],
  ])('%s takes several values: %s', (operator, multiple) => {
    render(
      <Harness rule={{ property: plan, operator: op(operator), value: null }} />
    )
    expect(screen.getByTestId('dynamicRules.0.value')).toHaveAttribute(
      'data-multiple',
      multiple
    )
  })

  it('keeps the first value when switching from In to Equals', async () => {
    render(
      <Harness
        rule={{ property: plan, operator: op('in'), value: [intune, entra] }}
      />
    )
    await waitFor(() => expect(form).not.toBeNull())

    act(() => form.setValue('dynamicRules.0.operator', op('eq')))

    await waitFor(() =>
      expect(form.getValues('dynamicRules.0.value')).toEqual(intune)
    )
  })

  it('wraps the value in a list when switching from Equals to Not In', async () => {
    render(
      <Harness rule={{ property: plan, operator: op('eq'), value: intune }} />
    )
    await waitFor(() => expect(form).not.toBeNull())

    act(() => form.setValue('dynamicRules.0.operator', op('notIn')))

    await waitFor(() =>
      expect(form.getValues('dynamicRules.0.value')).toEqual([intune])
    )
  })
})
