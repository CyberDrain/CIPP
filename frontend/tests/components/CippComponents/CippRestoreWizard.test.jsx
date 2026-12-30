import { describe, expect, it } from 'vitest'
import {
  getItemDisplayName,
  getItemSubtitle,
} from '../../../src/components/CippComponents/CippRestoreWizard'

const rule = (fields) => ({
  table: 'WebhookRules',
  PartitionKey: 'Webhookv2',
  RowKey: '52e60894-a82b-48d7-a460-e38be9c488b5',
  type: 'Audit.SharePoint',
  Tenants:
    '{"value":"AllTenants","label":"*All Tenants (AllTenants)","type":"Tenant"}',
  ...fields,
})

describe('webhook rule names in the restore wizard', () => {
  it('uses the alert comment', () => {
    expect(
      getItemDisplayName(rule({ AlertComment: ' AU: inbox rule changed ' }))
    ).toBe('AU: inbox rule changed')
  })

  it('without a comment, names the log and what the rule matches, for list and single inputs', () => {
    const Conditions = JSON.stringify([
      {
        Property: { value: 'List:Operation', label: 'Operation' },
        Input: [
          { value: 'FileDeleted', label: 'FileDeleted' },
          { value: 'FolderDeleted', label: 'FolderDeleted' },
        ],
      },
      {
        Property: { value: 'String', label: 'Workload' },
        Input: { value: 'SharePoint' },
      },
    ])
    expect(getItemDisplayName(rule({ AlertComment: '', Conditions }))).toBe(
      'SharePoint rule: FileDeleted, FolderDeleted, SharePoint'
    )
  })

  it('shows the tenants a rule covers, from one tenant or several', () => {
    expect(getItemSubtitle(rule({}))).toBe('*All Tenants (AllTenants)')
    expect(
      getItemSubtitle(
        rule({ Tenants: '[{"label":"Contoso"},{"value":"fabrikam.com"}]' })
      )
    ).toBe('Contoso, fabrikam.com')
    expect(getItemSubtitle(rule({ Tenants: null }))).toBeNull()
  })
})

describe('names for tables without a name field', () => {
  it('reads the field each table keeps its name in', () => {
    expect(
      getItemDisplayName({
        table: 'Baselines',
        RowKey: 'tenant_contoso.com-MessageEncryption-s1',
        standardName: 'MessageEncryption',
      })
    ).toBe('MessageEncryption')
    expect(
      getItemDisplayName({
        table: 'CustomPowershellScripts',
        RowKey: '1388abc4-fdc3-4312-9055-6f9841b09dba-v1',
        ScriptName: 'Users with only SMS or Voice MFA',
      })
    ).toBe('Users with only SMS or Voice MFA')
  })
})

describe('tenant group members and GDAP invites', () => {
  const member = {
    table: 'TenantGroupMembers',
    PartitionKey: 'Member',
    RowKey: 'g1-c1',
    GroupId: 'g1',
    customerId: 'c1',
  }
  const names = {
    tenants: new Map([['c1', 'Contoso']]),
    groups: new Map([['g1', 'Gold customers']]),
  }

  it('names a member by its tenant and shows its group', () => {
    expect(getItemDisplayName(member, names)).toBe('Contoso')
    expect(getItemSubtitle(member, 'Contoso', names)).toBe(
      'Group: Gold customers'
    )
  })

  it('falls back to the ids when the tenant or group is unknown', () => {
    const empty = { tenants: new Map(), groups: new Map() }
    expect(getItemDisplayName(member, empty)).toBe('c1')
    expect(getItemSubtitle(member, 'c1', empty)).toBe('Group: g1')
  })

  it('names a GDAP invite by its reference', () => {
    expect(
      getItemDisplayName({
        table: 'GDAPInvites',
        RowKey: 'f3a1c2d4-0000-0000-0000-000000000000',
        Reference: 'Contoso onboarding',
      })
    ).toBe('Contoso onboarding')
  })
})
