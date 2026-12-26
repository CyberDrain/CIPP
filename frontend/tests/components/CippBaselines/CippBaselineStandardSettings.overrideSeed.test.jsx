import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import {
  CippBaselineStandardSettings,
  variableValuesFromExpected,
} from '../../../src/components/CippBaselines/CippBaselineStandardSettings'

vi.mock('../../../src/hooks/use-custom-variables', () => ({
  useCustomVariableOptions: () => ({
    options: [{ label: '%max%', value: '%max%', variableType: 'integer' }],
    isLoading: false,
    isError: false,
  }),
}))

describe('variableValuesFromExpected', () => {
  it('maps the expected value back onto the variables of an expected template', () => {
    const standard = {
      expected: { preferredLanguage: '%Language%', fixed: true },
      variables: { Language: { type: 'textField' } },
    }
    expect(
      variableValuesFromExpected(standard, {
        preferredLanguage: 'de-DE',
        fixed: true,
      })
    ).toEqual({ Language: 'de-DE' })
  })

  it('skips a setting the baseline never saved, whose token is still in the expected value', () => {
    const standard = {
      expected: { colour: '%colour%', layout: { header: '%header%' } },
      variables: {
        colour: { type: 'colorPicker' },
        header: { type: 'switch', default: false },
      },
    }
    expect(
      variableValuesFromExpected(standard, {
        colour: '%colour%',
        layout: { header: true },
      })
    ).toEqual({ header: true })
  })

  it('reads the effective tier when the standard has no expected template', () => {
    const standard = {
      variables: {
        LockoutThreshold: { type: 'number', default: 10 },
        LockoutDurationInSeconds: { type: 'number', default: 60 },
      },
    }
    expect(
      variableValuesFromExpected(
        standard,
        { lockoutThreshold: '5' },
        { LockoutThreshold: 5, unrelated: 'x' }
      )
    ).toEqual({ LockoutThreshold: 5 })
  })
})

// An override form starts from the configured variables, so those must not fail the checks a typed value gets.
describe('CippBaselineStandardSettings validation of a configured variable', () => {
  const check = async (variables, initialValues) => {
    const form = { current: null }
    const Harness = () => {
      form.current = useForm({ mode: 'onChange' })
      return (
        <CippBaselineStandardSettings
          standard={{ name: 'Probe', variables }}
          formControl={form.current}
          namePrefix="variables"
          initialValues={initialValues}
        />
      )
    }
    renderWithProviders(<Harness />)
    await waitFor(() =>
      expect(form.current.getValues('variables')).toBeDefined()
    )
    return form.current.trigger()
  }

  const email = {
    contact: {
      type: 'textField',
      label: 'Contact',
      validators: {
        pattern: {
          value: '^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$',
          message: 'Not an e-mail',
        },
      },
    },
  }

  it.each([
    ['helpdesk@%defaultdomain%', true],
    ['%supportaddress%', true],
    ['helpdesk@contoso.com', true],
    ['helpdesk at contoso', false],
    ['100% sure', false],
  ])('format check on %s -> %s', async (contact, valid) => {
    expect(await check(email, { contact })).toBe(valid)
  })

  it.each([
    ['%brandcolour%', true],
    ['#F77F00', true],
    ['orange', false],
  ])('colour check on %s -> %s', async (colour, valid) => {
    const variables = { colour: { type: 'colorPicker', label: 'Colour' } }
    expect(await check(variables, { colour })).toBe(valid)
  })

  const lifetimes = {
    min: {
      type: 'number',
      label: 'Minimum',
      validators: {
        lessThanOrEqual: { field: 'max', message: 'Above the maximum' },
      },
    },
    max: { type: 'number', label: 'Maximum' },
  }

  it.each([
    [60, '%max%', true],
    [60, 480, true],
    [600, 480, false],
  ])('minimum %s against maximum %s -> %s', async (min, max, valid) => {
    expect(await check(lifetimes, { min, max })).toBe(valid)
  })
})
