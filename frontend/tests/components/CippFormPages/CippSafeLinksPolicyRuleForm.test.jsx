import { act, renderHook } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { safeLinksDataUtils } from '../../../src/components/CippFormPages/CippSafeLinksPolicyRuleForm'

const fakeForm = (values = {}) => ({
  getValues: () => values,
  reset: (next) => {
    values = next
  },
})

describe('Safe Links form data', () => {
  it.each(['Enabled', 'Disabled'])(
    'keeps the %s state of an edited template',
    (State) => {
      const form = fakeForm()
      safeLinksDataUtils.populateFormData(
        form,
        { State },
        { currentTenant: 'x' },
        'template'
      )
      const format = safeLinksDataUtils.createDataFormatter(form, 'template')
      expect(format(form.getValues()).State).toBe(State)
    }
  )

  it('describes the policy with the template description when it has none of its own', () => {
    const values = {
      TemplateName: 'Sales',
      TemplateDescription: 'For sales tenants',
    }
    const format = safeLinksDataUtils.createDataFormatter(
      fakeForm(values),
      'createTemplate'
    )
    expect(format(values).AdminDisplayName).toBe('For sales tenants')
  })

  describe('editing a rule', () => {
    const recipientFields = ['SentTo', 'SentToMemberOf', 'RecipientDomainIs']
    const loadRule = (rule) => {
      const { result } = renderHook(() => useForm())
      act(() =>
        safeLinksDataUtils.populateFormData(
          result.current,
          rule,
          { currentTenant: 'x' },
          'edit'
        )
      )
      return result.current
    }

    it('does not send the recipient conditions of a rule that has none when they are not edited', () => {
      const form = loadRule({
        PolicyName: 'P',
        RuleName: 'R',
        TrackClicks: false,
      })
      act(() => form.setValue('TrackClicks', true))
      const data = safeLinksDataUtils.createDataFormatter(
        form,
        'edit'
      )(form.getValues())
      recipientFields.forEach((field) => expect(data).not.toHaveProperty(field))
      expect(data.TrackClicks).toBe(true)
    })

    it('sends all three when a condition is added', () => {
      const form = loadRule({ PolicyName: 'P', RuleName: 'R' })
      act(() => form.setValue('SentTo', ['a@contoso.com']))
      const data = safeLinksDataUtils.createDataFormatter(
        form,
        'edit'
      )(form.getValues())
      expect(data.SentTo).toEqual(['a@contoso.com'])
      expect(data.SentToMemberOf).toEqual([])
      expect(data.RecipientDomainIs).toEqual([])
    })

    it('sends the emptied conditions, so the endpoint can refuse removing the last one', () => {
      const form = loadRule({
        PolicyName: 'P',
        RuleName: 'R',
        SentTo: ['a@contoso.com'],
      })
      act(() => form.setValue('SentTo', []))
      const data = safeLinksDataUtils.createDataFormatter(
        form,
        'edit'
      )(form.getValues())
      recipientFields.forEach((field) => expect(data[field]).toEqual([]))
    })
  })
})
