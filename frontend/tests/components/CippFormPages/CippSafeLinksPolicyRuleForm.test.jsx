import { safeLinksDataUtils } from '../../../src/components/CippFormPages/CippSafeLinksPolicyRuleForm'

const fakeForm = (values = {}) => ({
  getValues: () => values,
  reset: (next) => {
    values = next
  },
})

describe('Safe Links form data', () => {
  it.each(['Enabled', 'Disabled'])('keeps the %s state of an edited template', (State) => {
    const form = fakeForm()
    safeLinksDataUtils.populateFormData(form, { State }, { currentTenant: 'x' }, 'template')
    const format = safeLinksDataUtils.createDataFormatter(form, 'template')
    expect(format(form.getValues()).State).toBe(State)
  })

  it('describes the policy with the template description when it has none of its own', () => {
    const values = { TemplateName: 'Sales', TemplateDescription: 'For sales tenants' }
    const format = safeLinksDataUtils.createDataFormatter(fakeForm(values), 'createTemplate')
    expect(format(values).AdminDisplayName).toBe('For sales tenants')
  })
})
