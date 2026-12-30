import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import axios from 'axios'
import { LocalizationProvider } from '@mui/x-date-pickers/LocalizationProvider'
import { AdapterDateFns } from '@mui/x-date-pickers/AdapterDateFns'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

// real queries and saves over a fake server, everything around the settings cards is stubbed
vi.mock('axios', async (original) => {
  const actual = await original()
  return {
    ...actual,
    default: { ...actual.default, get: vi.fn(), post: vi.fn() },
  }
})
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({
  CippUserSwitcher: () => null,
}))
vi.mock('../../src/components/CippComponents/CippExchangeActions', () => ({
  default: () => [],
}))
vi.mock('../../src/components/CippCards/CippExchangeInfoCard', () => ({
  CippExchangeInfoCard: () => null,
}))
vi.mock('../../src/components/CippComponents/CippApiDialog', () => ({
  CippApiDialog: () => null,
}))
vi.mock('../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../src/components/CippCards/CippBannerListCard', () => ({
  CippBannerListCard: ({ items }) =>
    items.map((item) => (
      <button
        key={item.text}
        onClick={item.table?.refreshFunction}
      >{`Refresh ${item.text}`}</button>
    )),
}))
// like the real editor, it hands back its own version of the stored HTML as soon as it opens
vi.mock('../../src/components/CippComponents/CippRichTextField', () => ({
  default: function RichText({ convertedName, formControl, label }) {
    const value = formControl.watch(convertedName)
    const set = (next) =>
      formControl.setValue(convertedName, next, { shouldDirty: true })
    React.useEffect(() => {
      if (value?.includes('<body>'))
        set(value.replace(/<\/?(html|body)>|\n/g, '').replaceAll('&quot;', '"'))
    }, [value])
    return (
      <textarea
        aria-label={label}
        value={value ?? ''}
        onChange={(e) => set(e.target.value)}
      />
    )
  },
}))

import Page from '../../src/pages/identity/administration/users/user/exchange.jsx'

const stored = (text) => `<html>\n<body>\n<p>${text}</p>\n</body>\n</html>\n`
let server

beforeEach(() => {
  router.query = { userId: 'u1' }
  server = {
    u1: {
      external: 'stored@example.com',
      keepCopy: false,
      state: 'Enabled',
      message: 'Away one, &quot;back soon&quot;',
      attributes: { CustomAttribute1: 'one', CustomAttribute2: 'two' },
    },
    u2: {
      external: '',
      keepCopy: false,
      state: 'Disabled',
      message: 'Away two',
    },
  }
  axios.get.mockImplementation(async (url) => {
    const id = /UserId=(\w+)/i.exec(url)?.[1]
    const user = server[id]
    if (url.includes('/ListUsers')) {
      return {
        data: [
          {
            id,
            displayName: id,
            userPrincipalName: `${id}@contoso.com`,
            proxyAddresses: [],
          },
        ],
      }
    }
    if (url.includes('/ListOoO')) {
      return {
        data: {
          AutoReplyState: user.state,
          InternalMessage: stored(user.message),
          ExternalMessage: stored(user.message),
        },
      }
    }
    if (url.includes('/ListUserMailboxDetails')) {
      return {
        data: [
          {
            ForwardingAddress: user.external || null,
            ForwardAndDeliver: user.keepCopy,
            MailboxActionsData: { ForwardingSmtpAddress: user.external },
            Mailbox: [
              {
                UserPrincipalName: `${id}@contoso.com`,
                RecipientLimits: user.limit ?? '500',
                ...user.attributes,
              },
            ],
            Permissions: [],
          },
        ],
      }
    }
    return { data: [] }
  })
  axios.post.mockResolvedValue({ data: { Results: 'Saved' } })
})

const settings = { settings: settingsWith({ currentTenant: 'contoso.com' }) }
const openCard = async (user, name) => {
  await user.click(await screen.findByRole('heading', { name }))
  // the card that was open closes first
  await waitFor(() =>
    expect(screen.getAllByRole('button', { name: 'Submit' })).toHaveLength(1)
  )
}
const submit = (user) =>
  user.click(screen.getByRole('button', { name: 'Submit' }))
const refreshMailbox = (user) =>
  user.click(
    screen.getByRole('button', { name: 'Refresh Mailbox Permissions' })
  )
const reads = (endpoint) =>
  axios.get.mock.calls.filter(([url]) => url.includes(endpoint)).length
// a save reloads its card a second later
const reloaded = (endpoint, before) =>
  waitFor(() => expect(reads(endpoint)).toBe(before + 1), { timeout: 3000 })
const external = () =>
  screen.findByRole('textbox', { name: 'External Email Address' })
const keepCopy = () => screen.getByRole('switch')
const autoReply = () =>
  screen.findByRole('combobox', { name: 'Auto Reply State' })
const internalMessage = () =>
  screen.findByRole('textbox', { name: 'Internal Message' })

const PageWithSwitcher = () => {
  const [, rerender] = React.useState('u1')
  const switchTo = (userId) => {
    Object.assign(router, { query: { userId } })
    rerender(userId)
  }
  return (
    <LocalizationProvider dateAdapter={AdapterDateFns}>
      <button onClick={() => switchTo('u2')}>Next user</button>
      <Page />
    </LocalizationProvider>
  )
}
const openPage = async (card) => {
  const user = userEvent.setup()
  renderWithProviders(<PageWithSwitcher />, settings)
  await openCard(user, card)
  return user
}

describe('User exchange page - unsaved input', () => {
  it('keeps the auto-reply on screen when forwarding is saved', async () => {
    const user = await openPage('Out Of Office')
    await user.type(await internalMessage(), ' and typed')
    await openCard(user, 'Mailbox Forwarding')
    const before = reads('/ListUserMailboxDetails')
    await submit(user)
    await reloaded('/ListUserMailboxDetails', before)

    await openCard(user, 'Out Of Office')
    expect(await autoReply()).toHaveValue('Enabled')
    expect((await internalMessage()).value).toMatch(/Away one.* and typed/)
  })

  it('keeps the forwarding choice on screen when the auto-reply is saved', async () => {
    const user = await openPage('Out Of Office')
    await autoReply()
    const before = reads('/ListOoO')
    await submit(user)
    await reloaded('/ListOoO', before)

    await openCard(user, 'Mailbox Forwarding')
    expect(await external()).toHaveValue('stored@example.com')
  })

  it('keeps a typed address on Refresh and still loads what changed in the other fields', async () => {
    const user = await openPage('Mailbox Forwarding')
    await user.clear(await external())
    await user.type(await external(), 'typed@example.com')
    server.u1.external = 'changed@example.com'
    server.u1.keepCopy = true
    await refreshMailbox(user)

    await waitFor(() => expect(keepCopy()).toBeChecked())
    expect(await external()).toHaveValue('typed@example.com')
  })

  it('keeps a typed address when forwarding was turned off on the server', async () => {
    const user = await openPage('Mailbox Forwarding')
    await user.clear(await external())
    await user.type(await external(), 'typed@example.com')
    server.u1.external = ''
    server.u1.keepCopy = true
    await refreshMailbox(user)

    await waitFor(() => expect(keepCopy()).toBeChecked())
    expect(await external()).toHaveValue('typed@example.com')
  })

  it('loads a changed custom attribute next to one with unsaved input', async () => {
    const user = await openPage('Custom Attributes')
    const values = () =>
      screen.getAllByRole('textbox', { name: 'Value' }).map((box) => box.value)
    await waitFor(() => expect(values()).toEqual(['one', 'two']))
    await user.type(
      screen.getAllByRole('textbox', { name: 'Value' })[0],
      ' typed'
    )
    server.u1.attributes = {
      CustomAttribute1: 'one',
      CustomAttribute2: 'two changed',
    }
    await refreshMailbox(user)

    await waitFor(() =>
      expect(values().sort()).toEqual(['one typed', 'two changed'])
    )
  })

  it('loads a changed recipient limit into an opened but untouched card', async () => {
    const user = await openPage('Recipient Limits')
    const limit = () => screen.getByRole('spinbutton')
    expect(limit()).toHaveValue(500)
    server.u1.limit = '400'
    await refreshMailbox(user)

    await waitFor(() => expect(limit()).toHaveValue(400))
  })

  it('loads a message changed on the server into an opened but untouched card', async () => {
    const user = await openPage('Out Of Office')
    await internalMessage()
    server.u1.message = 'Changed elsewhere'
    server.u1.state = 'Disabled'
    await user.click(
      screen
        .getByLabelText('Refresh Out Of Office data')
        .querySelector('button')
    )

    await waitFor(async () =>
      expect((await internalMessage()).value).toContain('Changed elsewhere')
    )
    expect(await autoReply()).toHaveValue('Disabled')
  })

  it('follows the server again for a card once it is saved', async () => {
    const user = await openPage('Mailbox Forwarding')
    await user.clear(await external())
    await user.type(await external(), 'typed@example.com')
    server.u1.external = 'typed@example.com'
    const before = reads('/ListUserMailboxDetails')
    await submit(user)
    await reloaded('/ListUserMailboxDetails', before)

    server.u1.external = 'changed@example.com'
    await refreshMailbox(user)
    await waitFor(async () =>
      expect(await external()).toHaveValue('changed@example.com')
    )
  })

  it("shows the next user's settings, not what was typed for the previous one", async () => {
    const user = await openPage('Mailbox Forwarding')
    await user.clear(await external())
    await user.type(await external(), 'typed@example.com')
    await user.click(screen.getByRole('button', { name: 'Next user' }))

    await openCard(user, 'Mailbox Forwarding')
    await waitFor(() =>
      expect(screen.getByRole('radio', { name: /Disable Email/ })).toBeChecked()
    )
    await openCard(user, 'Out Of Office')
    expect((await internalMessage()).value).toContain('Away two')
  })
})
