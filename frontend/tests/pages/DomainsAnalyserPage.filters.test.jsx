import { render } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import Page from '../../src/pages/tenant/standards/domains-analyser'
import { CippTablePage } from '../../src/components/CippComponents/CippTablePage.jsx'
import { getCippFormatting } from '../../src/utils/get-cipp-formatting'
import { booleanEqualsFilterFn } from '../../src/utils/get-cipp-filter-variant'

vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/hooks/use-settings', () => ({
  useSettings: () => ({ currentTenant: 'contoso.onmicrosoft.com' }),
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: vi.fn(() => null),
}))
vi.mock('../../src/components/CippTable/CippQueueTracker', () => ({ CippQueueTracker: () => null }))
vi.mock('../../src/components/CippCards/CippDomainCards', () => ({ CippDomainCards: () => null }))
vi.mock('../../src/components/CippComponents/DomainAnalyserDialog', () => ({
  DomainAnalyserDialog: () => null,
}))
vi.mock('../../src/components/CippPdf/DomainReportDialog', () => ({
  DomainReportDialog: () => null,
}))

const presets = () => {
  render(<Page />)
  return CippTablePage.mock.calls.at(-1)[0].filters
}
const preset = (name) => presets().find((filter) => filter.filterName === name).value

// the column's default text filter looks for the preset value inside the cell text, ignoring case
it.each([
  ['None', true],
  ['', true],
  ['Quarantine', false],
  ['Reject', false],
])('DMARC preset treats a policy of "%s" as not enforced: %s', (policy, expected) => {
  const [{ id, value, filterFn }] = preset('DMARC not enforced')
  expect(id).toBe('DMARCActionPolicy')
  // no filterFn: a saved preset is restored without its filter mode, which would turn a pattern into literal text
  expect(filterFn).toBeUndefined()
  const cellText = getCippFormatting(policy, id, 'text')
  expect(cellText.toLowerCase().includes(value.toLowerCase())).toBe(expected)
})

it('DKIM and SPF presets pick the domains where the check is off', () => {
  // yes/no columns filter on the raw value by default, so these need no filterFn of their own
  for (const [name, column] of [['DKIM not enabled', 'DKIMEnabled'], ['SPF failing', 'SPFPassAll']]) {
    const [{ id, value, filterFn }] = preset(name)
    expect(id).toBe(column)
    expect(filterFn).toBeUndefined()
    expect(booleanEqualsFilterFn({ original: { [column]: false } }, id, value)).toBe(true)
    expect(booleanEqualsFilterFn({ original: { [column]: true } }, id, value)).toBe(false)
  }
})

it('offers the SPF lookup count and DKIM key size as table columns', () => {
  render(<Page />)
  const { simpleColumns } = CippTablePage.mock.calls.at(-1)[0]
  expect(simpleColumns).toEqual(expect.arrayContaining(['SPFLookupCount', 'DKIMKeySize']))
})
