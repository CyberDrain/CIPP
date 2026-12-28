import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { CippApiDialog } from '../../../src/components/CippComponents/CippApiDialog'
import { useCippUserActions } from '../../../src/components/CippComponents/CippUserActions'
import CippExchangeActions from '../../../src/components/CippComponents/CippExchangeActions'

const apiState = vi.hoisted(() => ({ mutate: null }))

vi.mock('../../../src/api/ApiCall', () => {
  const idle = () => ({
    isSuccess: false,
    isPending: true,
    isFetching: false,
    isError: false,
    data: undefined,
  })
  return {
    ApiGetCall: idle,
    ApiGetCallWithPagination: idle,
    ApiPostCall: () => ({
      mutate: apiState.mutate,
      isPending: false,
      isIdle: true,
      reset: () => {},
    }),
  }
})

const Dialog = ({ useActions, row }) => {
  const action = useActions().find(
    (entry) => entry.label === 'Set Priority Account'
  )
  return (
    <CippApiDialog
      createDialog={{ open: true, handleClose: () => {} }}
      title={action.label}
      fields={action.fields}
      api={action}
      row={row}
    />
  )
}

describe.each([
  ['Users', useCippUserActions, { userPrincipalName: 'ceo@contoso.com' }],
  ['Mailboxes', CippExchangeActions, { UPN: 'ceo@contoso.com' }],
])('Set Priority Account on %s', (page, useActions, row) => {
  beforeEach(() => {
    apiState.mutate = vi.fn()
  })

  it.each([
    ['Mark as priority account', 'true'],
    ['Remove the priority account mark', 'false'],
  ])('posts the account for "%s"', async (choice, value) => {
    const user = userEvent.setup()
    renderWithProviders(<Dialog useActions={useActions} row={row} />)

    await user.click(screen.getByRole('radio', { name: choice }))
    await user.click(screen.getByRole('button', { name: 'Confirm' }))

    await waitFor(() => expect(apiState.mutate).toHaveBeenCalledTimes(1))
    const { url, data } = apiState.mutate.mock.calls[0][0]
    expect(url).toBe('/api/ExecSetPriorityAccount')
    expect(data).toEqual({
      tenantFilter: 'testdomain.com',
      ID: 'ceo@contoso.com',
      PriorityAccount: value,
    })
  })
})
