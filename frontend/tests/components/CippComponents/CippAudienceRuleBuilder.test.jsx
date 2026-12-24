import { useEffect } from 'react'
import { act, screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import { CippAudienceRuleBuilder } from '../../../src/components/CippComponents/CippAudienceRuleBuilder'

// Switching a condition's property or operator kept the old value, so a single value reached a multi-select
// ("selectedValues.some is not a function") and an operator the new property does not have stayed selected.
const properties = [
  {
    name: 'department',
    label: 'Department',
    kind: 'string',
    operators: ['eq', 'in', 'notContains'],
  },
  {
    name: 'accountEnabled',
    label: 'Account enabled',
    kind: 'bool',
    operators: ['eq'],
  },
]

const Harness = ({ condition, onReady }) => {
  const formControl = useForm({
    defaultValues: {
      rule: { match: 'all', conditions: [condition], exclude: [] },
    },
  })
  useEffect(() => {
    onReady(formControl)
  }, [formControl, onReady])
  return (
    <CippAudienceRuleBuilder
      formControl={formControl}
      properties={properties}
      audiences={[]}
    />
  )
}

const option = (value) => ({ label: value, value })

describe('CippAudienceRuleBuilder', () => {
  it('turns a single value into a list when the operator switches to one that takes several', async () => {
    let form
    renderWithProviders(
      <Harness
        condition={{
          type: 'property',
          property: option('department'),
          operator: option('eq'),
          value: 'Sales',
        }}
        onReady={(f) => (form = f)}
      />
    )
    act(() => form.setValue('rule.conditions.0.operator', option('in')))
    await waitFor(() =>
      expect(form.getValues('rule.conditions.0.value')).toEqual(['Sales'])
    )
    expect(
      screen.getByRole('combobox', { name: /^Values/ })
    ).toBeInTheDocument()
  })

  it('clears an operator and value the new property does not support, without crashing', async () => {
    let form
    renderWithProviders(
      <Harness
        condition={{
          type: 'property',
          property: option('department'),
          operator: option('in'),
          value: ['IT'],
        }}
        onReady={(f) => (form = f)}
      />
    )
    act(() =>
      form.setValue('rule.conditions.0.property', option('accountEnabled'))
    )
    await waitFor(() =>
      expect(form.getValues('rule.conditions.0.operator')).toBe(null)
    )
    expect(form.getValues('rule.conditions.0.value')).toBe(null)
    act(() => form.setValue('rule.conditions.0.operator', option('eq')))
    expect(
      await screen.findByRole('combobox', { name: /^Value/ })
    ).toBeInTheDocument()
  })

  it('refuses to submit a condition without a property, condition or value', async () => {
    let form
    renderWithProviders(
      <Harness condition={{ type: 'property' }} onReady={(f) => (form = f)} />
    )
    let valid
    await act(async () => {
      valid = await form.trigger()
    })
    expect(valid).toBe(false)
    expect(await screen.findByText('Pick a property')).toBeInTheDocument()
    act(() => {
      form.setValue('rule.conditions.0.property', option('department'))
      form.setValue('rule.conditions.0.operator', option('eq'))
    })
    await act(async () => {
      valid = await form.trigger()
    })
    expect(valid).toBe(false)
    expect(await screen.findByText('Enter a value')).toBeInTheDocument()
  })

  it('keeps a value that already fits when the property changes', async () => {
    let form
    renderWithProviders(
      <Harness
        condition={{
          type: 'property',
          property: option('department'),
          operator: option('in'),
          value: ['IT'],
        }}
        onReady={(f) => (form = f)}
      />
    )
    act(() =>
      form.setValue(
        'rule.conditions.0.property',
        { label: 'Department', value: 'department' },
        { shouldDirty: true }
      )
    )
    await waitFor(() =>
      expect(form.getValues('rule.conditions.0.value')).toEqual(['IT'])
    )
  })
})
