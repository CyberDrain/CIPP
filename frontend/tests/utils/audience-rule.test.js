import {
  previewChange,
  previewReason,
} from '../../src/components/CippComponents/CippAudiencePreview'
import {
  audienceRuleToForm,
  describeCondition,
  fitConditionValue,
  fixedValueOptions,
  formToAudienceRule,
  operatorLabel,
  operatorNeedsValue,
  operatorTakesDays,
  operatorTakesList,
} from '../../src/utils/audience-rule'
import { ensureM365Licenses } from '../../src/utils/m365-licenses-data'

const properties = [
  { name: 'department', label: 'Department', kind: 'string' },
  { name: 'accountEnabled', label: 'Account enabled', kind: 'bool' },
  { name: 'lastSignIn', label: 'Last sign-in', kind: 'date' },
  { name: 'license', label: 'Licences', kind: 'array' },
  { name: 'groupMember', label: 'Member of group', kind: 'group' },
]
const audiences = [{ GUID: 'a-1', name: 'Admins' }]

describe('formToAudienceRule', () => {
  it('converts every kind of condition into the stored rule', () => {
    const form = {
      match: 'all',
      conditions: [
        {
          type: 'property',
          property: { label: 'Department', value: 'department' },
          operator: { value: 'eq' },
          value: 'Sales',
        },
        {
          type: 'property',
          property: { value: 'accountEnabled' },
          operator: { value: 'eq' },
          value: 'true',
        },
        {
          type: 'property',
          property: { value: 'lastSignIn' },
          operator: { value: 'olderThan' },
          value: '90',
        },
        {
          type: 'property',
          property: { value: 'license' },
          operator: { value: 'containsAny' },
          value: [{ label: 'E3', value: 'sku-1' }, 'sku-2'],
        },
        {
          type: 'property',
          property: { value: 'groupMember' },
          operator: { value: 'in' },
          value: { label: 'Staff', value: 'g-1' },
        },
        {
          type: 'property',
          property: { value: 'department' },
          operator: { value: 'notContains' },
          value: 'Temp',
        },
        {
          type: 'property',
          property: { value: 'groupMember' },
          operator: { value: 'notIn' },
          value: [
            { label: 'Audience: Admins', value: 'audience:a-1' },
            'Staff',
          ],
        },
        {
          type: 'group',
          match: 'any',
          conditions: [
            {
              type: 'property',
              property: { value: 'department' },
              operator: { value: 'in' },
              value: ['IT', ''],
            },
          ],
        },
      ],
    }
    expect(formToAudienceRule(form, properties)).toEqual({
      match: 'all',
      conditions: [
        { property: 'department', operator: 'eq', value: 'Sales' },
        { property: 'accountEnabled', operator: 'eq', value: true },
        { property: 'lastSignIn', operator: 'olderThan', value: 'P90D' },
        {
          property: 'license',
          operator: 'containsAny',
          value: ['sku-1', 'sku-2'],
        },
        { property: 'groupMember', operator: 'in', value: ['g-1'] },
        { property: 'department', operator: 'notContains', value: 'Temp' },
        {
          property: 'groupMember',
          operator: 'notIn',
          value: ['audience:a-1', 'Staff'],
        },
        {
          match: 'any',
          conditions: [
            { property: 'department', operator: 'in', value: ['IT'] },
          ],
        },
      ],
    })
  })

  it('defaults to matching all conditions', () => {
    expect(formToAudienceRule({ conditions: [] }, properties)).toEqual({
      match: 'all',
      conditions: [],
    })
  })
})

describe('audienceRuleToForm', () => {
  it('round-trips a saved rule through the form', () => {
    const rule = {
      match: 'any',
      conditions: [
        { property: 'department', operator: 'startsWith', value: 'Sal' },
        { property: 'accountEnabled', operator: 'eq', value: false },
        { property: 'lastSignIn', operator: 'newerThan', value: 'P30D' },
        { property: 'license', operator: 'containsAll', value: ['sku-1'] },
        {
          match: 'all',
          conditions: [
            {
              property: 'groupMember',
              operator: 'notIn',
              value: ['g-1', 'audience:a-1'],
            },
          ],
        },
      ],
    }
    const form = audienceRuleToForm(rule, properties, audiences)
    expect(form.conditions[0].property).toEqual({
      label: 'Department',
      value: 'department',
    })
    expect(form.conditions[1].value).toEqual({ label: 'No', value: false })
    expect(form.conditions[2].value).toBe(30)
    expect(form.conditions[4].conditions[0].value).toEqual([
      { label: 'g-1', value: 'g-1' },
      { label: 'Audience: Admins', value: 'audience:a-1' },
    ])
    expect(formToAudienceRule(form, properties)).toEqual(rule)
  })
})

describe('typed values', () => {
  it('loads fixed and suggested values as the options their pickers show, and saves them back', () => {
    const typed = [
      {
        name: 'userType',
        kind: 'string',
        values: [
          { label: 'Member', value: 'Member' },
          { label: 'Guest', value: 'Guest' },
        ],
      },
      {
        name: 'riskLevel',
        kind: 'string',
        values: [{ label: 'High', value: 'high' }],
      },
      { name: 'extensionAttribute3', kind: 'string', suggest: true },
    ]
    const rule = {
      match: 'all',
      conditions: [
        { property: 'userType', operator: 'eq', value: 'Guest' },
        { property: 'riskLevel', operator: 'in', value: ['high'] },
        {
          property: 'extensionAttribute3',
          operator: 'notContains',
          value: 'Temp',
        },
      ],
    }
    const form = audienceRuleToForm(rule, typed, [])
    expect(form.conditions[0].value).toEqual({ label: 'Guest', value: 'Guest' })
    expect(form.conditions[1].value).toEqual([{ label: 'High', value: 'high' }])
    expect(form.conditions[2].value).toEqual({ label: 'Temp', value: 'Temp' })
    expect(formToAudienceRule(form, typed)).toEqual(rule)
  })
})

describe('describeCondition', () => {
  it('describes conditions in plain words with labelled values', () => {
    const typed = [
      ...properties,
      {
        name: 'riskLevel',
        label: 'Risk level',
        kind: 'string',
        values: [{ label: 'High', value: 'high' }],
      },
    ]
    const describe = (node) => describeCondition(node, typed, audiences)
    expect(
      describe({ property: 'riskLevel', operator: 'in', value: ['high'] })
    ).toBe('Risk level is one of High')
    expect(
      describe({ property: 'lastSignIn', operator: 'olderThan', value: 'P90D' })
    ).toBe('Last sign-in more than 90 days ago')
    expect(
      describe({ property: 'accountEnabled', operator: 'eq', value: false })
    ).toBe('Account enabled equals No')
    expect(describe({ property: 'license', operator: 'isEmpty' })).toBe(
      'Licences has none'
    )
    expect(
      describe({
        property: 'groupMember',
        operator: 'notIn',
        value: ['audience:a-1', 'Staff'],
      })
    ).toBe('Member of group is not a member of Audience: Admins, Staff')
    expect(
      describe({
        match: 'any',
        conditions: [
          { property: 'department', operator: 'eq', value: 'IT' },
          { property: 'department', operator: 'notContains', value: 'Temp' },
        ],
      })
    ).toBe('(Department equals IT or Department does not contain Temp)')
  })
})

describe('previewReason', () => {
  const labels = ['Department equals Sales', 'Account enabled equals Yes']
  it('says why a user is in or out', () => {
    expect(
      previewReason({ member: true, failed: [] }, { match: 'all' }, labels, [])
    ).toBe('Meets every condition')
    expect(
      previewReason(
        { member: false, failed: [1] },
        { match: 'all' },
        labels,
        []
      )
    ).toBe('Does not meet: Account enabled equals Yes')
    expect(
      previewReason({ member: true, failed: 0 }, { match: 'any' }, labels, [])
    ).toBe('Meets: Account enabled equals Yes')
    expect(
      previewReason(
        { member: false, failed: [0, 1] },
        { match: 'any' },
        labels,
        []
      )
    ).toBe('Meets none of the conditions')
  })
})

describe('fitConditionValue', () => {
  it('fits a value to what the operator takes, and keeps a value that already fits', () => {
    const list = ['IT']
    expect(fitConditionValue(list, 'in', 'string')).toBe(list)
    expect(fitConditionValue('Sales', 'in', 'string')).toEqual(['Sales'])
    expect(fitConditionValue(undefined, 'containsAny', 'array')).toEqual([])
    expect(fitConditionValue(['IT', 'HR'], 'eq', 'string')).toBe('IT')
    expect(fitConditionValue([], 'eq', 'string')).toBe(null)
    expect(fitConditionValue('Sales', 'olderThan', 'date')).toBe(null)
    expect(fitConditionValue(30, 'olderThan', 'date')).toBe(30)
    expect(fitConditionValue('Sales', 'eq', 'bool')).toBe(null)
    expect(
      fitConditionValue({ label: 'Yes', value: true }, 'eq', 'bool')
    ).toEqual({ label: 'Yes', value: true })
    expect(fitConditionValue(['g-1'], 'in', 'group')).toEqual(['g-1'])
    expect(fitConditionValue('kept', 'exists', 'string')).toBe('kept')
  })
})

describe('previewChange', () => {
  it('names what editing the rules does to each object', () => {
    expect(previewChange({ member: true, before: false })).toBe('Joins')
    expect(previewChange({ member: false, before: true })).toBe('Leaves')
    expect(previewChange({ member: true, before: true })).toBe('Stays')
    expect(previewChange({ member: false, before: false })).toBe('Not included')
  })
})

describe('operator helpers', () => {
  it('describes operators in plain English and knows what value each takes', () => {
    expect(operatorLabel('olderThan', 'date')).toBe('more than ... days ago')
    expect(operatorLabel('in', 'group')).toBe('is a member of')
    expect(operatorNeedsValue('isEmpty')).toBe(false)
    expect(operatorTakesList('eq', 'group')).toBe(true)
    expect(operatorTakesList('eq', 'string')).toBe(false)
    expect(operatorTakesDays('newerThan')).toBe(true)
  })
})

describe('licence pickers', () => {
  it('lists licences and service plans separately, by the id Graph assigns', async () => {
    await ensureM365Licenses()
    expect(fixedValueOptions({ picker: 'licenses' })).toContainEqual({
      label: 'Microsoft 365 Business Premium',
      value: 'cbdc14ab-d96c-4c30-b9f4-6ada7cdc1d46',
    })
    const plans = fixedValueOptions({ picker: 'servicePlans' })
    expect(plans).toContainEqual({
      label: 'Microsoft Intune',
      value: 'c1ec4a95-1f05-45b3-a911-aa3fa01094f5',
    })
    expect(new Set(plans.map((p) => p.value)).size).toBe(plans.length)
  })
})
