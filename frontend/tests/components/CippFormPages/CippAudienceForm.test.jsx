import { useEffect } from 'react'
import { act, screen, waitFor } from '@testing-library/react'
import { useForm, useFormState } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import {
  CippAudienceForm,
  audienceFormDefaults,
  audienceFormToBody,
  audienceToFormValues,
  presetLicences,
} from '../../../src/components/CippFormPages/CippAudienceForm'
import audiencePresets from '../../../src/data/audiencePresets.json'
import presetProperties from '../../mocks/audienceProperties.json'

const properties = [
  {
    name: 'department',
    label: 'Department',
    kind: 'string',
    operators: ['eq'],
    objectTypes: ['users'],
  },
  {
    name: 'mfaRegistered',
    label: 'MFA registered',
    kind: 'bool',
    operators: ['eq'],
    objectTypes: ['users'],
    licence: 'Entra ID P1 or P2',
  },
  {
    name: 'devices.isCompliant',
    label: 'Compliant',
    kind: 'bool',
    operators: ['eq'],
    objectTypes: ['devices'],
  },
]

// What CippFormPage's Save button reads: it is enabled only when the form is valid and changed.
const SaveState = ({ control }) => {
  const { isValid, isDirty } = useFormState({ control })
  return <span data-testid="save-state">{`${isValid}/${isDirty}`}</span>
}

const Harness = ({ onReady, catalog = properties }) => {
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: audienceFormDefaults,
  })
  useEffect(() => {
    onReady(formControl)
  }, [formControl, onReady])
  return (
    <>
      <CippAudienceForm
        formControl={formControl}
        properties={catalog}
        audiences={[]}
      />
      <SaveState control={formControl.control} />
    </>
  )
}

describe('CippAudienceForm', () => {
  // Catalog entries the presets use, as ListAudienceProperties returns them.
  it.each(audiencePresets.map((p) => [p.name, p]))(
    'can save the %s preset as is',
    async (_, preset) => {
      let form
      renderWithProviders(
        <Harness onReady={(f) => (form = f)} catalog={presetProperties} />
      )
      act(() =>
        form.setValue('preset', { label: preset.name, value: preset.id })
      )
      await waitFor(() =>
        expect(screen.getByTestId('save-state')).toHaveTextContent('true/true')
      )
    }
  )

  it('saves rules for each member type turned on, and keeps devices and groups in a plain security group', async () => {
    let form
    renderWithProviders(<Harness onReady={(f) => (form = f)} />)
    act(() => {
      form.setValue('groupType', {
        label: 'Mail-enabled security group',
        value: 'mailEnabledSecurity',
      })
      form.setValue('roleAssignable', true)
      form.setValue('rules.devices.conditions.0', {
        type: 'property',
        property: { label: 'Compliant', value: 'devices.isCompliant' },
        operator: { value: 'eq' },
        value: { label: 'Yes', value: true },
      })
      form.setValue('include.devices', true)
    })
    await waitFor(() =>
      expect(form.getValues('groupType').value).toBe('security')
    )
    expect(form.getValues('roleAssignable')).toBe(false)
    expect(await screen.findByText('Devices must match')).toBeInTheDocument()
    const body = audienceFormToBody(form.getValues(), properties)
    expect(Object.keys(body.rules)).toEqual(['users', 'devices'])
    expect(body.rules.devices.conditions[0]).toEqual({
      property: 'devices.isCompliant',
      operator: 'eq',
      value: true,
    })
    expect(body.groupType).toBe('security')
    expect(body.roleAssignable).toBe(false)
    expect(body.maxRemovalPercent).toBe(null)
    expect(body.allowEmptyGroup).toBe(true)
    expect(
      screen.queryByRole('switch', { name: /Role-assignable/ })
    ).not.toBeInTheDocument()
    act(() => form.setValue('include.users', false))
    expect(
      Object.keys(audienceFormToBody(form.getValues(), properties).rules)
    ).toEqual(['devices'])
  })

  it('fills the form from a preset, ready to edit or save as is', async () => {
    let form
    renderWithProviders(<Harness onReady={(f) => (form = f)} />)
    act(() =>
      form.setValue('preset', {
        label: 'Non-compliant devices',
        value: 'noncompliant-devices',
      })
    )
    await waitFor(() =>
      expect(form.getValues('name')).toBe('Non-compliant devices')
    )
    // Ready to save as is, without touching a field.
    await waitFor(() =>
      expect(screen.getByTestId('save-state')).toHaveTextContent('true/true')
    )
    expect(form.getValues('include')).toEqual({
      users: false,
      devices: true,
      groups: false,
    })
    const body = audienceFormToBody(form.getValues(), [
      ...properties,
      {
        name: 'devices.complianceState',
        kind: 'string',
        operators: ['eq'],
        objectTypes: ['devices'],
      },
    ])
    expect(body.rules).toEqual({
      devices: {
        match: 'all',
        conditions: [
          {
            property: 'devices.complianceState',
            operator: 'eq',
            value: 'noncompliant',
          },
        ],
      },
    })
  })

  it('shows the removal limit next to its switch only when it is on', async () => {
    let form
    renderWithProviders(<Harness onReady={(f) => (form = f)} />)
    expect(
      screen.queryByRole('spinbutton', { name: /Max %/ })
    ).not.toBeInTheDocument()
    act(() => form.setValue('limitRemovals', true))
    expect(
      await screen.findByRole('spinbutton', { name: /Max %/ })
    ).toBeInTheDocument()
    expect(
      audienceFormToBody(
        { ...form.getValues(), maxRemovalPercent: 30 },
        properties
      ).maxRemovalPercent
    ).toBe(30)
  })

  it('saves users to always include and owners, and a users group with only named users', () => {
    const values = {
      ...audienceFormDefaults,
      name: 'Break glass',
      include: { users: false, devices: false, groups: false },
      groupType: {
        label: 'Mail-enabled security group',
        value: 'mailEnabledSecurity',
      },
      alwaysInclude: [
        { label: 'bg@%defaultdomain%', value: 'bg@%defaultdomain%' },
        { label: ' ', value: ' ' },
      ],
      ownerList: [{ label: 'Jane', value: 'Jane' }],
      ownerRulesOn: true,
      ownerRules: {
        match: 'all',
        conditions: [
          {
            type: 'property',
            property: { label: 'Department', value: 'department' },
            operator: { value: 'eq' },
            value: 'IT',
          },
        ],
      },
    }
    const body = audienceFormToBody(values, properties)
    expect(body.alwaysInclude).toEqual(['bg@%defaultdomain%'])
    expect(body.ownerList).toEqual(['Jane'])
    expect(body.ownerRules.conditions[0]).toEqual({
      property: 'department',
      operator: 'eq',
      value: 'IT',
    })
    expect(body.rules).toEqual({})
    // Named users alone make a users-only audience, so the mail-enabled kind is kept.
    expect(body.groupType).toBe('mailEnabledSecurity')
    expect(
      audienceFormToBody({ ...values, ownerRulesOn: false }, properties)
        .ownerRules
    ).toBe(null)
    const back = audienceToFormValues(body, properties, [])
    expect(back.alwaysInclude).toEqual([
      { label: 'bg@%defaultdomain%', value: 'bg@%defaultdomain%' },
    ])
    expect(back.ownerRulesOn).toBe(true)
  })

  it('names the licences a preset needs, nested conditions included', () => {
    const preset = {
      rules: {
        users: {
          match: 'all',
          conditions: [
            { property: 'department', operator: 'eq', value: 'IT' },
            {
              match: 'any',
              conditions: [
                { property: 'mfaRegistered', operator: 'eq', value: false },
              ],
            },
          ],
        },
      },
    }
    expect(presetLicences(preset, properties)).toEqual(['Entra ID P1 or P2'])
    expect(
      presetLicences(
        { rules: { users: preset.rules.users.conditions[0] } },
        properties
      )
    ).toEqual([])
  })
})
