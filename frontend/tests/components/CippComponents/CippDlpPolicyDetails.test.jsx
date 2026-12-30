import React from 'react'
import { screen, within } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import policies from '../../mocks/dlp-policies.json'
import templates from '../../mocks/dlp-templates.json'
import plainExchangePolicy from '../../../../backend/Tests/Fixtures/Dlp/plain-exchange-policy.json'
import {
  CippDlpPolicyDetails,
  CippDlpTemplateDetails,
} from '../../../src/components/CippComponents/CippDlpPolicyDetails'

const tableProps = vi.hoisted(() => ({ current: null }))
vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return <div data-testid="table-page-stub" />
  },
}))

import PoliciesPage from '../../../src/pages/security/compliance/dlp/index.jsx'
import TemplatesPage from '../../../src/pages/security/compliance/dlp-templates/index.jsx'

const policy = (name) => policies.find((row) => row.Name === name)
const template = (name) => templates.find((row) => row.name === name)
const ruleCard = (name) => screen.getByText(name).closest('.MuiCard-root')
const item = (card, label) => within(card).getByText(label).closest('li')

describe('CippDlpPolicyDetails', () => {
  it('shows the one rule of a policy whose rules arrive as a single object', () => {
    const row = policy('Exchange only')
    expect(Array.isArray(row.AssociatedRules)).toBe(false)

    renderWithProviders(<CippDlpPolicyDetails row={row} />)

    const card = ruleCard('Exchange only R')
    expect(item(card, 'Status')).toHaveTextContent('On')
    expect(item(card, 'Blocks access')).toHaveTextContent('No')
    expect(item(card, 'Severity')).toHaveTextContent('Low')
    expect(item(card, 'Sensitive information types')).toHaveTextContent(
      'Credit Card Number'
    )
  })

  it('shows every rule of a policy with several, with its severity and whether it blocks', () => {
    renderWithProviders(
      <CippDlpPolicyDetails row={policy('U.S. Financial Data')} />
    )

    const high = ruleCard('High volume of content detected U.S. Financial')
    expect(item(high, 'Severity')).toHaveTextContent('High')
    expect(item(high, 'Blocks access')).toHaveTextContent('Yes')
    expect(
      screen.getByText('Low volume of content detected U.S. Financial')
    ).toBeInTheDocument()
  })

  it('says a rule uses an advanced condition when its types are only inside it', () => {
    const row = policy('Default policy for Teams')
    renderWithProviders(<CippDlpPolicyDetails row={row} />)

    expect(
      screen.getAllByText(/^Default Teams DLP policy rule$|^Teams Content/)
    ).toHaveLength(4)
    const card = ruleCard('Teams Content matches Source Code Default Rule')
    expect(item(card, 'Sensitive information types')).toHaveTextContent(
      'Advanced condition'
    )
  })

  it('keeps a simple rule simple when Purview also returns serialized conditions', () => {
    const { Policy, Rule } = plainExchangePolicy
    renderWithProviders(
      <CippDlpPolicyDetails row={{ ...Policy, AssociatedRules: Rule }} />
    )

    expect(
      within(ruleCard(Rule.Name)).queryByText('Advanced condition')
    ).not.toBeInTheDocument()
  })

  it.each([
    ['Exchange senders in a group', 'Email from members of', 'Sales Team'],
    [
      'One site and OneDrive shared by one user',
      'OneDrive files shared by',
      'User Two',
    ],
  ])('shows the sender scope of %s by name', (name, label, value) => {
    const { container } = renderWithProviders(
      <CippDlpPolicyDetails row={policy(name)} />
    )

    const card = screen.getByText('Who it applies to').closest('.MuiCard-root')
    expect(item(card, label)).toHaveTextContent(value)
    expect(container).not.toHaveTextContent('PrimarySmtpAddress')
  })

  it('shows a Copilot policy as applying to everyone in Microsoft 365 Copilot', () => {
    renderWithProviders(
      <CippDlpPolicyDetails
        row={policy(
          'Default DLP policy - Protect sensitive M365 Copilot interactions'
        )}
      />
    )

    const card = screen.getByText('Who it applies to').closest('.MuiCard-root')
    expect(item(card, 'Microsoft 365 Copilot')).toHaveTextContent(
      /^Microsoft 365 CopilotEveryone$/
    )
    expect(screen.queryByText('Administrative units')).not.toBeInTheDocument()
    expect(
      screen.getByText(/ABA Routing Number.* and 81 more$/)
    ).toBeInTheDocument()
  })

  it.each([
    ['PolicyConstraints', '{"AdministrativeUnit":["6d1a-au"]}'],
    ['PolicyRBACScopes', ['6d1a-au']],
  ])(
    'shows a Copilot policy limited to administrative units through %s',
    (field, value) => {
      const row = policy(
        'Default DLP policy - Protect sensitive M365 Copilot interactions'
      )
      renderWithProviders(
        <CippDlpPolicyDetails row={{ ...row, [field]: value }} />
      )

      const card = screen
        .getByText('Who it applies to')
        .closest('.MuiCard-root')
      expect(item(card, 'Administrative units')).toHaveTextContent(
        'Limited to 1 administrative unit'
      )
      expect(item(card, 'Microsoft 365 Copilot')).toHaveTextContent(
        'Everyone in its administrative units'
      )
    }
  )

  it('adds no scope card to a policy with no sender scope or Copilot location', () => {
    renderWithProviders(
      <CippDlpPolicyDetails row={policy('Teams users and a group')} />
    )

    expect(screen.queryByText('Who it applies to')).not.toBeInTheDocument()
    expect(screen.queryByText('Microsoft 365 Copilot')).not.toBeInTheDocument()
  })
})

describe('CippDlpTemplateDetails', () => {
  it('explains how repair and manual deploy use a complete template, and lists a location kept as text', () => {
    renderWithProviders(
      <CippDlpTemplateDetails row={template('Exchange only')} />
    )

    const alert = screen.getByRole('alert')
    expect(alert).toHaveTextContent(/^Complete copy of the policy\./)
    expect(alert).toHaveTextContent(
      'Repair by a baseline or standard can clear settings and remove Exchange, SharePoint and OneDrive locations the template lacks; Deploy DLP Policy only adds and changes.'
    )
    const card = screen.getByText('Where it applies').closest('.MuiCard-root')
    expect(item(card, 'Exchange')).toHaveTextContent('All')
    expect(
      item(ruleCard('Exchange only R'), 'Sensitive information types')
    ).toHaveTextContent('Credit Card Number')
  })

  it('explains partial rule defaults and lists locations stored as lists and text', () => {
    const row = template('Teams users and a group')
    expect(row.CompleteSnapshot).toBeUndefined()
    expect(typeof row.TeamsLocationException).toBe('string')

    renderWithProviders(<CippDlpTemplateDetails row={row} />)

    const alert = screen.getByRole('alert')
    expect(alert).toHaveTextContent(/^Partial copy of the policy\./)
    expect(alert).toHaveTextContent(
      "Deploying it only adds and changes what it holds, except that a rule's on or off, access blocking and severity settings it leaves out go back to Microsoft's defaults."
    )
    const card = screen.getByText('Where it applies').closest('.MuiCard-root')
    expect(item(card, 'Teams')).toHaveTextContent(
      'User One, Sales Team, User Three'
    )
    expect(item(card, 'Teams exceptions')).toHaveTextContent('User Four')
  })

  it('shows when a template sets rule flags per tenant', () => {
    const row = template('Teams users and a group')
    const [rule] = row.RuleParams
    renderWithProviders(
      <CippDlpTemplateDetails
        row={{
          ...row,
          RuleParams: [
            { ...rule, Disabled: '%dlpdisabled%', BlockAccess: '%dlpblock%' },
          ],
        }}
      />
    )

    const card = ruleCard(rule.Name)
    expect(item(card, 'Status')).toHaveTextContent(
      'Set per tenant (%dlpdisabled%)'
    )
    expect(item(card, 'Blocks access')).toHaveTextContent(
      'Set per tenant (%dlpblock%)'
    )
  })
})

describe('DLP pages More Info', () => {
  it('opens the policy details beside the info card and lists the exception lists', () => {
    renderWithProviders(<PoliciesPage />)

    const { offCanvas } = tableProps.current
    expect(offCanvas.extendedInfoFields).toEqual(
      expect.arrayContaining([
        'TeamsLocationException',
        'SharePointLocationException',
      ])
    )
    expect(offCanvas.children(policy('Exchange only')).type).toBe(
      CippDlpPolicyDetails
    )
  })

  it('drops the template fields that never hold a value and opens the template details', () => {
    renderWithProviders(<TemplatesPage />)

    const { offCanvas, simpleColumns } = tableProps.current
    for (const field of ['Workload', 'Enabled']) {
      expect(simpleColumns).not.toContain(field)
      expect(offCanvas.extendedInfoFields).not.toContain(field)
    }
    expect(offCanvas.children(template('Exchange only')).type).toBe(
      CippDlpTemplateDetails
    )
  })
})
