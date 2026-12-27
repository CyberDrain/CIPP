import { describe, expect, it } from 'vitest'
import { toTemplateForm } from '../../../src/components/CippComponents/CippAgentBlueprintTemplateDrawer'

const GRAPH = '00000003-0000-0000-c000-000000000000'
const granted = (type, name, id, extra) => ({
  appId: GRAPH,
  type,
  name,
  id,
  consentType: 'AllPrincipals',
  ...extra,
})
const permissions = [
  granted('Application', 'AgentIdentity.CreateAsManager', 'built-in'),
  granted('Application', 'User.Read.All', 'role-1'),
  granted('Application', 'Mail.Read', 'role-2'),
  granted('Delegated', 'User.Read', 'scope-1'),
  granted('Delegated', 'Files.Read', 'scope-2'),
  granted('Delegated', 'Mail.Send', 'scope-3', { consentType: 'Principal' }),
]
const capture = (inheritablePermissions) =>
  toTemplateForm({
    blueprint: {
      Tenant: 'contoso.com',
      displayName: 'Support',
      sponsorNames: ['Megan@Contoso.com', 'alex@fabrikam.com', 'AI Team', null],
      permissions,
      inheritablePermissions,
    },
  }).permissions
const inherits = (kind, scopes, roleKind, roleIds) => [
  { resourceAppId: GRAPH, kind, scopes, roleKind, roleIds },
]
const names = (form) =>
  Object.values(form).flatMap((api) => [
    ...api.applicationPermissions.map((item) => item.value),
    ...api.delegatedPermissions.map((item) => item.value),
  ])

describe('toTemplateForm', () => {
  it('captures sponsors without the source tenant domain', () => {
    const form = toTemplateForm({
      blueprint: {
        Tenant: 'contoso.com',
        sponsorNames: [
          'Megan@Contoso.com',
          'alex@fabrikam.com',
          'AI Team',
          null,
        ],
      },
    })
    expect(form.sponsors.map((item) => item.value)).toEqual([
      'Megan@%defaultdomain%',
      'alex@fabrikam.com',
      'AI Team',
    ])
    expect(form.permissions).toEqual({})
  })

  it.each([
    ['nothing when agents inherit nothing', [], []],
    [
      'only the listed ones',
      inherits('enumerated', ['User.Read', 'Mail.Send'], 'enumerated', [
        'role-2',
      ]),
      ['Mail.Read', 'User.Read'],
    ],
    // Never the built-in permission or a single user's consent, even when everything is inherited.
    [
      'every tenant-wide grant',
      inherits('allAllowed', [], 'allAllowed', []),
      ['User.Read.All', 'Mail.Read', 'User.Read', 'Files.Read'],
    ],
  ])('captures %s', (_, inheritable, expected) => {
    expect(names(capture(inheritable))).toEqual(expected)
  })
})
