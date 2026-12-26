// "Create Tenant Override" must open with what the baseline sets for every variable of every standard,
// not with the definition's default. Each definition gets a non-default value, in the row the engine stores.
import fs from 'node:fs'
import path from 'node:path'
import { describe, it, expect } from 'vitest'
import { variableValuesFromExpected } from '../../../src/components/CippBaselines/CippBaselineStandardSettings'

const ROOT = path.resolve(
  __dirname,
  '../../../../backend/Config/BaselineStandards'
)
const definitions = fs
  .readdirSync(ROOT, { recursive: true })
  .filter((file) => file.endsWith('.json'))
  .map((file) => JSON.parse(fs.readFileSync(path.join(ROOT, file), 'utf8')))

// Standards with no override form of their own.
const exceptions = {
  ManualTask: 'a manual task has no override action',
  IntuneTemplatePackage: 'a package never becomes a row, its members do',
  ConditionalAccessTemplatePackage:
    'a package never becomes a row, its members do',
}

// These hooks return the whole policy as the expected value: displayName is the policy's name, not the template.
const policyExpected = ['ConditionalAccessTemplate', 'IntuneTemplate']

const nonDefault = (
  key,
  { type, multiple, options, default: fallback, recommended }
) => {
  const taken = [fallback, recommended]
  if (type === 'switch') return !(fallback ?? recommended ?? false)
  if (type === 'number') return Number(fallback ?? recommended ?? 0) + 7
  const picked = (options ?? []).filter(
    (option) => !taken.includes(option.value)
  )
  if (multiple) {
    return picked.length
      ? picked.slice(0, 2)
      : [{ label: `${key} one`, value: `${key}-one` }]
  }
  return picked.length ? picked[picked.length - 1].value : `set-${key}`
}

// Expand-CIPPBaselineToken and $ResolveAnyOf: exact tokens take the value, a picker entry loses its label.
const plain = (value) =>
  Array.isArray(value) ? value.map(plain) : (value?.value ?? value)
const render = (template, variables) => {
  if (typeof template === 'string') {
    const name = template.match(/^%(\w+)%$/)?.[1]
    return name && name in variables ? plain(variables[name]) : template
  }
  if (Array.isArray(template))
    return template.map((entry) => render(entry, variables))
  if (template?.$anyOf) return render(template.$anyOf[0], variables)
  if (template && typeof template === 'object') {
    return Object.fromEntries(
      Object.entries(template).map(([key, child]) => [
        key,
        render(child, variables),
      ])
    )
  }
  return template
}

// The engine hands a list of one on as its only entry, so that is what the row's expected value holds.
const collapsed = (value) =>
  Array.isArray(value) && value.length === 1 ? value[0] : value

// What Invoke-CIPPBaselineStandard stores on the row and on its effective tier.
const engineRow = (definition, variables) => {
  const item = Object.fromEntries(
    Object.entries(variables).map(([key, value]) => [key, collapsed(value)])
  )
  const expected = definition.expected
    ? render(definition.expected, item)
    : null
  return {
    expectedValue: policyExpected.includes(definition.name)
      ? { displayName: 'Name of the deployed policy', state: 'enabled' }
      : expected,
    tier: {
      value: definition.prepare ? variables : expected,
      configured: definition.read?.rows ? variables : undefined,
    },
  }
}

const cases = definitions
  .filter((definition) => !exceptions[definition.name])
  .map((definition) => [
    definition.name,
    definition,
    // A locked variable always shows the definition's own value.
    Object.fromEntries(
      Object.entries(definition.variables ?? {})
        .filter(([, variable]) => !variable.locked)
        .map(([key, variable]) => [key, nonDefault(key, variable)])
    ),
  ])

describe('override form seed, every baseline standard', () => {
  it('reads the whole catalogue', () => {
    expect(cases.length).toBeGreaterThan(280)
  })

  it.each(cases)('%s', (name, definition, variables) => {
    const { expectedValue, tier } = engineRow(definition, variables)
    const seed = {
      ...variableValuesFromExpected(definition, expectedValue, tier.value),
      ...tier.configured,
    }

    // A multi-select field reads plain text as a list of one.
    const shown = Object.fromEntries(
      Object.keys(variables).map((key) => [
        key,
        definition.variables[key].multiple && typeof seed[key] === 'string'
          ? [seed[key]]
          : plain(seed[key]),
      ])
    )
    const configured = Object.fromEntries(
      Object.entries(variables).map(([key, value]) => [key, plain(value)])
    )
    expect(shown).toEqual(configured)
  })
})
