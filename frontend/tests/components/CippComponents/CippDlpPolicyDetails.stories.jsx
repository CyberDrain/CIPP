import React from 'react'
import { expect, within } from 'storybook/test'
import { CippOffCanvas } from '../../../src/components/CippComponents/CippOffCanvas'
import {
  CippDlpPolicyDetails,
  CippDlpTemplateDetails,
} from '../../../src/components/CippComponents/CippDlpPolicyDetails'
import policies from '../../mocks/dlp-policies.json'
import templates from '../../mocks/dlp-templates.json'

export default {
  title: 'Components/CippDlpPolicyDetails',
  component: CippDlpPolicyDetails,
  parameters: { layout: 'fullscreen' },
}

const policyFields = [
  'Name',
  'Comment',
  'Mode',
  'Enabled',
  'ScopedLocations',
  'ExchangeLocation',
  'SharePointLocation',
  'OneDriveLocation',
  'TeamsLocation',
  'EndpointDlpLocation',
  'SharePointLocationException',
  'OneDriveLocationException',
  'TeamsLocationException',
  'EndpointDlpLocationException',
  'RuleCount',
  'CreatedBy',
  'WhenCreatedUTC',
  'WhenChangedUTC',
]

const panel = (row, fields, Details) => ({
  render: () => (
    <CippOffCanvas
      visible
      size="lg"
      extendedData={row}
      extendedInfoFields={fields}
      onClose={() => {}}
    >
      {(data) => <Details row={data} />}
    </CippOffCanvas>
  ),
  play: async ({ canvasElement }) => {
    const body = canvasElement.ownerDocument.body
    await within(body).findByText('Rules')
    const cards = [...body.querySelectorAll('.MuiDrawer-paper .MuiCard-root')]
    const measured = cards.map(
      (card) =>
        `${card.querySelector('.MuiCardHeader-title')?.textContent || 'Info'}: ${card.clientHeight} of ${card.scrollHeight}`
    )
    const unclipped = cards.map(
      (card) =>
        `${card.querySelector('.MuiCardHeader-title')?.textContent || 'Info'}: ${card.scrollHeight} of ${card.scrollHeight}`
    )
    await expect(cards.length).toBeGreaterThan(2)
    await expect(measured).toEqual(unclipped)
  },
})

const policy = (name) => policies.find((row) => row.Name === name)
const template = (name) => templates.find((row) => row.name === name)

export const SenderScopedPolicy = panel(
  policy('Exchange senders in a group'),
  policyFields,
  CippDlpPolicyDetails
)

export const CopilotDefaultPolicy = panel(
  policy('Default DLP policy - Protect sensitive M365 Copilot interactions'),
  policyFields,
  CippDlpPolicyDetails
)

export const PartialTemplate = panel(
  template('Teams users and a group'),
  ['name', 'comments', 'Mode', 'GUID'],
  CippDlpTemplateDetails
)
