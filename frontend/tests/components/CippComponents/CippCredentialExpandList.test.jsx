import React from 'react'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import axios from 'axios'
import { renderWithProviders } from '../../test-utils'
import { CippCredentialExpandList } from '../../../src/components/CippComponents/CippCredentialExpandList'

vi.mock('axios')

const first = { keyId: 'key-1', displayName: 'first' }

// stands in for the page, which reloads the app after a change
const Host = ({ before, after, onReload = () => {}, ...props }) => {
  const [credentials, setCredentials] = React.useState(before)
  const reload = () => {
    onReload()
    setCredentials(after)
  }
  return (
    <CippCredentialExpandList
      credentials={credentials}
      credentialType="password"
      appType="applications"
      graphObjectId="object-1"
      tenantFilter="contoso.com"
      canRemove
      onRemoved={reload}
      canAdd
      onAdded={reload}
      {...props}
    />
  )
}

const remove = async () => {
  fireEvent.click(screen.getByRole('button', { name: 'credential actions' }))
  fireEvent.click(await screen.findByRole('menuitem', { name: 'Remove' }))
  fireEvent.click(await screen.findByRole('button', { name: 'Confirm' }))
}

describe('CippCredentialExpandList', () => {
  beforeEach(() => {
    axios.post.mockReset()
  })

  it.each([
    ['password', 'Remove client secret'],
    ['key', 'Remove certificate'],
  ])(
    'shows the error in the dialog when removing a %s is refused',
    async (credentialType, title) => {
      const onReload = vi.fn()
      axios.post.mockRejectedValue({
        response: {
          status: 500,
          data: {
            Results: {
              resultText: 'Failed to Remove credential: refused',
              state: 'error',
            },
          },
        },
      })
      renderWithProviders(
        <Host
          before={[first]}
          after={[]}
          credentialType={credentialType}
          onReload={onReload}
        />
      )
      await remove()

      expect(
        await screen.findByText(/Failed to Remove credential: refused/)
      ).toBeInTheDocument()
      expect(screen.getByText(title)).toBeInTheDocument()
      expect(onReload).not.toHaveBeenCalled()
      expect(axios.post.mock.calls[0].slice(0, 2)).toEqual([
        '/api/ExecManageAppCredentials',
        {
          tenantFilter: 'contoso.com',
          Id: 'object-1',
          AppType: 'applications',
          Action: 'Remove',
          CredentialType: credentialType,
          KeyId: 'key-1',
        },
      ])
    }
  )

  it('reloads the app and keeps the result when the last secret is removed', async () => {
    axios.post.mockResolvedValue({
      status: 200,
      data: {
        Results: { resultText: 'Successfully removed key-1', state: 'success' },
      },
    })
    renderWithProviders(<Host before={[first]} after={[]} />)
    await remove()

    await screen.findByText('No secrets configured.')
    expect(screen.getByText('Successfully removed key-1')).toBeInTheDocument()
  })

  it.each([
    ['succeeds', (settle) => settle.resolve({ status: 200, data: {} })],
    ['fails', (settle) => settle.reject(new Error('refused'))],
  ])(
    'cannot be closed until the removal %s, so two never overlap',
    async (_outcome, answer) => {
      const settle = {}
      axios.post.mockReturnValue(
        new Promise((resolve, reject) =>
          Object.assign(settle, { resolve, reject })
        )
      )
      renderWithProviders(<Host before={[first]} after={[first]} />)
      await remove()
      await waitFor(() => expect(axios.post).toHaveBeenCalled())

      fireEvent.click(screen.getByRole('button', { name: 'Close' }))
      // long enough for a dialog that does close to be gone
      await new Promise((resolve) => setTimeout(resolve, 600))
      expect(screen.getByRole('dialog')).toBeInTheDocument()

      answer(settle)
      await waitFor(() => {
        const close = screen.queryByRole('button', { name: 'Close' })
        if (close) fireEvent.click(close)
        expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
      })
    }
  )

  it('keeps the new secret on screen when it is the first one', async () => {
    const writeText = vi.fn().mockResolvedValue()
    vi.stubGlobal('navigator', { ...navigator, clipboard: { writeText } })
    axios.post.mockResolvedValue({
      status: 200,
      data: {
        Results: {
          resultText: 'Client secret created',
          copyField: 'not-a-real-secret',
          state: 'success',
        },
      },
    })
    renderWithProviders(<Host before={[]} after={[first]} />)
    fireEvent.click(screen.getByRole('button', { name: 'Add secret' }))
    fireEvent.click(await screen.findByRole('button', { name: 'Confirm' }))

    await waitFor(() =>
      expect(screen.getByText('keyId: key-1')).toBeInTheDocument()
    )
    expect(screen.getByText('Client secret created')).toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Copy to clipboard' }))
    expect(writeText).toHaveBeenCalledWith('not-a-real-secret')
    vi.unstubAllGlobals()
  })
})
