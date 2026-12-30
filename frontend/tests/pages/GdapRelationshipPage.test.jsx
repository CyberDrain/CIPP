import React, { useState } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { act, fireEvent, screen } from '@testing-library/react'
import axios from 'axios'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('axios', () => ({ default: { get: vi.fn() }, isAxiosError: () => false }))
vi.mock('../../src/utils/cippVersion', () => ({ buildVersionedHeaders: async () => ({}) }))
vi.mock('../../src/layouts/index', () => ({ Layout: ({ children }) => children }))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: function Layout({ title, actionsData, children }) {
    const [dialogRow, setDialogRow] = useState()
    return (
    <div>
      <button onClick={() => setDialogRow(actionsData)}>Terminate</button>
      {dialogRow && <div role="dialog">{dialogRow.id}</div>}
      <h4>{title}</h4>
      <div data-testid="actions">{actionsData?.id ?? 'none'}</div>
      {children}
    </div>
    )
  },
}))
vi.mock('../../src/components/CippComponents/CippGdapRelationshipSwitcher', () => ({
  CippGdapRelationshipSwitcher: () => null,
}))
vi.mock('../../src/components/CippComponents/CippGdapActions', () => ({ default: () => [] }))
vi.mock('../../src/components/CippComponents/CippHead', () => ({ CippHead: () => null }))
vi.mock('../../src/components/CippTable/CippDataTable', () => ({ CippDataTable: () => null }))
vi.mock('../../src/components/CippCards/CippPropertyListCard', () => ({
  CippPropertyListCard: ({ propertyItems }) => (
    <div data-testid="card">{propertyItems.find((item) => item.label === 'Customer')?.value}</div>
  ),
}))

import Page from '../../src/pages/tenant/gdap-management/relationships/relationship/index.jsx'

const relationship = (id, displayName) => ({
  id,
  displayName: `CIPP_${id}`,
  status: 'active',
  customer: { displayName, tenantId: `tenant-${id}` },
  accessDetails: { unifiedRoles: [] },
})
const relationships = { a: relationship('a', 'Contoso'), b: relationship('b', 'Fabrikam') }

const renderPage = () => {
  let rerender
  const Harness = () => {
    const [, setCount] = useState(0)
    rerender = () => setCount((count) => count + 1)
    return <Page />
  }
  renderWithProviders(<Harness />)
  return (id) =>
    act(async () => {
      router.query = { id }
      rerender()
    })
}

const expectRelationship = async (id) => {
  const { displayName } = relationships[id].customer
  expect(await screen.findByRole('heading', { name: new RegExp(displayName) })).toBeInTheDocument()
  expect(screen.getByTestId('actions')).toHaveTextContent(id)
  expect(screen.getByTestId('card')).toHaveTextContent(displayName)
}

describe('GDAP relationship page', () => {
  beforeEach(() => {
    router.query = { id: 'a' }
    axios.get.mockImplementation(async (url) => ({
      data: { Results: [relationships[url.split('id=')[1]]] },
    }))
  })

  it('points the actions and the details card at the relationship in the title after switching back', async () => {
    const openRelationship = renderPage()
    await expectRelationship('a')
    await openRelationship('b')
    await expectRelationship('b')
    await openRelationship('a')
    await expectRelationship('a')
  })

  it('closes an open action dialog when the admin goes to another relationship', async () => {
    const openRelationship = renderPage()
    await expectRelationship('a')
    fireEvent.click(screen.getByRole('button', { name: 'Terminate' }))
    expect(screen.getByRole('dialog')).toHaveTextContent('a')
    await openRelationship('b')
    await expectRelationship('b')
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
  })

  it('offers no relationship to the actions while the next one loads', async () => {
    const openRelationship = renderPage()
    await expectRelationship('a')
    axios.get.mockReturnValue(new Promise(() => {}))
    await openRelationship('b')
    expect(screen.getByRole('heading', { name: 'Loading...' })).toBeInTheDocument()
    expect(screen.getByTestId('actions')).toHaveTextContent('none')
  })
})
