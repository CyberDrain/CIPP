import { describe, expect, it } from 'vitest'
import {
  policyActions,
  policyParts,
} from '../../../src/components/CippComponents/CippMobileConfigImportDrawer'

// Results shape from Invoke-ExecMobileConfigImport: the conversion is tenant independent, so no tenant comes back.
const result = {
  displayName: 'Contoso Agent',
  payloadCount: 6,
  catalog: {
    displayName: 'Contoso Agent',
    description:
      "Converted from the configuration profile 'agent.mobileconfig'.",
    RawJSON: '{"name":"Contoso Agent","platforms":"macOS","settings":[]}',
    settingCount: 31,
  },
  custom: {
    displayName: 'Contoso Agent - Custom',
    description:
      "The parts of the configuration profile 'agent.mobileconfig' that the settings catalog cannot hold.",
    RawJSON:
      '{"@odata.type":"#microsoft.graph.macOSCustomConfiguration","displayName":"Contoso Agent - Custom"}',
    payloadCount: 1,
  },
}
const part = (key) => policyParts.find((item) => item.key === key)

describe('policyActions', () => {
  it.each([
    ['catalog', '!Catalog'],
    ['custom', '!Device'],
  ])('saves and deploys the %s part as its own template type', (key, type) => {
    const actions = policyActions(result, part(key), 'contoso.onmicrosoft.com')
    expect(actions.map((action) => action.api.data.TemplateType)).toEqual([
      type,
      type,
    ])
    expect(actions.map((action) => action.row.RawJSON)).toEqual([
      result[key].RawJSON,
      result[key].RawJSON,
    ])
  })

  it('deploys unassigned to the tenant picked in the drawer', () => {
    const [, deploy] = policyActions(
      result,
      part('custom'),
      'contoso.onmicrosoft.com'
    )
    expect(deploy.api.url).toBe('/api/AddPolicy')
    expect(deploy.api.data.tenantFilter).toBe('tenantFilter')
    expect(deploy.row.tenantFilter).toBe('contoso.onmicrosoft.com')
    expect(deploy.api.data.AssignTo).toBe('!on')
  })

  it('offers only saving as a template until a tenant is picked', () => {
    expect(
      policyActions(result, part('catalog'), undefined).map(
        (action) => action.api.url
      )
    ).toEqual(['/api/AddIntuneTemplate'])
  })
})
