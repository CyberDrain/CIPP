import React from 'react'
import { screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import { CippGDAPResults } from '../../../src/components/CippSettings/CippGDAPResults'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)

const passMessage =
  'User is a member of a group for each of the 15 recommended GDAP roles'
const failMessage =
  'User is not a member of a group for every recommended GDAP role. Click Details for more information.'

const renderCard = (results) =>
  renderWithProviders(
    <CippGDAPResults
      importReport={{
        Results: {
          GDAPIssues: [],
          MissingGroups: [],
          Memberships: [{ displayName: 'AdminAgents' }],
          RoleMappingResults: [],
          ...results,
        },
      }}
      offcanvasVisible={false}
      setOffcanvasVisible={() => {}}
      setCardIcon={() => {}}
      isPrimaryPartner={true}
    />
  )

describe('CippGDAPResults recommended GDAP roles', () => {
  it('passes for renamed groups when the check reports no missing groups', () => {
    renderCard({
      Memberships: [
        { displayName: 'AdminAgents' },
        { displayName: 'Contoso Exchange Admins' },
      ],
    })

    expect(screen.getByText(passMessage)).toBeInTheDocument()
  })

  it('fails when the service account is missing from a mapped group', () => {
    renderCard({
      MissingGroups: [
        { Name: 'Contoso Exchange Admins', Type: 'SAM User Membership' },
      ],
    })

    expect(screen.getByText(failMessage)).toBeInTheDocument()
  })

  it('reports a missing AdminAgents membership separately', () => {
    renderCard({
      Memberships: [],
      MissingGroups: [{ Name: 'AdminAgents', Type: 'SAM User Membership' }],
    })

    expect(
      screen.getByText('User is not a member of the AdminAgents group')
    ).toBeInTheDocument()
    expect(screen.getByText(passMessage)).toBeInTheDocument()
  })
})
