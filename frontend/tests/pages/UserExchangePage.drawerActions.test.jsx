import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
import { api, getResult, postResult } from '../mocks/api-call'

const cards = vi.hoisted(() => ({}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({ CippUserSwitcher: () => null }))
vi.mock('../../src/components/CippComponents/CippExchangeActions', () => ({ default: () => [] }))
vi.mock('../../src/components/CippCards/CippExchangeInfoCard', () => ({ CippExchangeInfoCard: () => null }))
vi.mock('../../src/components/CippFormPages/CippExchangeSettingsForm', () => ({ default: () => null }))
vi.mock('../../src/components/CippCards/CippBannerListCard', () => ({
  CippBannerListCard: ({ items }) => {
    items.forEach((item) => (cards[item.text] = item.table))
    return null
  },
}))

import Page from '../../src/pages/identity/administration/users/user/exchange.jsx'

const upn = 'jane@contoso.com'
const empty = getResult({ data: [] })
const rule = { Identity: 'jane\\1', Name: 'Move invoices', Enabled: true }
const routes = {
  ListUsers: getResult({
    data: [{ id: 'u1', userPrincipalName: upn, proxyAddresses: [`SMTP:${upn}`, 'smtp:alias@contoso.com'] }],
  }),
  ListUserMailboxDetails: getResult({
    data: [{ Permissions: [{ User: 'bob@contoso.com', AccessRights: 'FullAccess' }] }],
  }),
  ListUserTrustedBlockedSenders: getResult({
    data: [
      {
        UserPrincipalName: upn,
        Type: 'Trusted Sender/Domain',
        TypeProperty: 'TrustedSendersAndDomains',
        Value: 'fabrikam.com',
      },
    ],
  }),
  ListUserMailboxRules: getResult({ data: [rule] }),
  ListCalendarPermissions: getResult({
    data: [
      { User: 'Default', AccessRights: ['AvailabilityOnly'], FolderName: 'Calendar' },
      { User: 'bob@contoso.com', AccessRights: ['Editor'], FolderName: 'Calendar' },
    ],
  }),
  ListContactPermissions: getResult({
    data: [
      { User: 'Anonymous', AccessRights: ['None'], FolderName: 'Contacts' },
      { User: 'bob@contoso.com', AccessRights: ['Editor'], FolderName: 'Contacts' },
    ],
  }),
}

describe('User exchange page - row drawer actions', () => {
  let post
  let postOptions

  beforeEach(() => {
    router.query = { userId: 'u1' }
    api.get = (opts) =>
      routes[(opts?.url ?? '').replace(/^\/api\//, '').split('?')[0]] ?? empty
    post = postResult()
    postOptions = []
    api.post = (opts) => {
      postOptions.push(opts)
      return post
    }
    renderWithProviders(<Page />, { settings: settingsWith({ currentTenant: 'contoso.com' }) }).unmount()
  })

  // the drawer CippDataTable opens for a row of the card
  const openDrawer = (card, match) => {
    const table = cards[card]
    renderWithProviders(table.offCanvas.children(table.data.find(match)), {
      settings: settingsWith({ currentTenant: 'contoso.com' }),
    })
  }
  const run = async (label) => {
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: label }))
    await user.click(within(await screen.findByRole('dialog')).getByRole('button', { name: 'Confirm' }))
    return post.mutate.mock.calls[0][0].data
  }

  it('names the user whose mailbox permission is removed', async () => {
    openDrawer('Mailbox Permissions', () => true)
    expect((await run('Remove Permission')).permissions).toEqual([
      { UserID: 'bob@contoso.com', PermissionLevel: 'FullAccess', Modification: 'Remove' },
    ])
  })

  it('names the trusted or blocked sender that is removed', async () => {
    openDrawer('Trusted and Blocked Senders/Domains', () => true)
    expect([].concat(await run('Remove Entry'))[0]).toMatchObject({
      userPrincipalName: upn,
      typeProperty: 'TrustedSendersAndDomains',
      value: 'fabrikam.com',
    })
  })

  it.each([
    ['Make Primary', 'MakePrimary'],
    ['Remove Proxy Address', 'RemovedAliases'],
  ])('sends the address of an alias with %s', async (label, field) => {
    openDrawer('Proxy Addresses', (row) => row.Type === 'Alias')
    expect((await run(label))[field]).toBe('smtp:alias@contoso.com')
  })

  it('does not offer to remove the primary address', () => {
    openDrawer('Proxy Addresses', (row) => row.Type === 'Primary')
    expect(screen.getByRole('button', { name: 'Remove Proxy Address' })).toHaveAttribute('aria-disabled', 'true')
  })

  it.each([
    ['Calendar permissions', 'Default'],
    ['Contact permissions', 'Anonymous'],
  ])('%s: blocks removing the built-in %s entry but not a real one', (card, builtIn) => {
    openDrawer(card, (row) => row.User === builtIn)
    openDrawer(card, (row) => row.User !== builtIn)
    const [builtInButton, userButton] = screen.getAllByRole('button', { name: 'Remove Permission' })
    expect(builtInButton).toHaveAttribute('aria-disabled', 'true')
    expect(userButton).not.toHaveAttribute('aria-disabled')
  })

  it('reloads the rules after a rule is disabled from the drawer', async () => {
    openDrawer('Current Mailbox Rules', () => true)
    await run('Disable Mailbox Rule')
    expect(postOptions.at(-1).relatedQueryKeys).toBe('MailboxRules-u1')
  })

  it('reloads the rules after enabling or disabling from the table', () => {
    const { actions } = cards['Current Mailbox Rules']
    for (const label of ['Enable Mailbox Rule', 'Disable Mailbox Rule']) {
      expect(actions.find((action) => action.label === label).relatedQueryKeys).toBe('MailboxRules-u1')
    }
  })
})
