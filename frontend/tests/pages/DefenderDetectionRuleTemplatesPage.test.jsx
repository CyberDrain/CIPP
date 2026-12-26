import { act, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import starters from '../../src/data/DefenderDetectionRuleStarters.json'
import {
  formToTemplate,
  templateToForm,
  validTechniques,
} from '../../src/utils/defender-detection-rules'

const tableProps = vi.hoisted(() => ({ current: null }))
const permissions = vi.hoisted(() => ({ granted: [] }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({
    checkPermissions: (required) =>
      required.some((entry) => permissions.granted.includes(entry)),
  }),
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return props.cardButton ?? null
  },
}))
vi.mock('../../src/components/CippComponents/CippCodeBlock', () => ({
  CippCodeBlock: ({ code }) => <pre data-testid="query">{code}</pre>,
}))
vi.mock('../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ children, footer, visible, title }) =>
    visible ? (
      <div>
        <h1>{title}</h1>
        {children}
        {footer}
      </div>
    ) : null,
}))
vi.mock('../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))

import Page from '../../src/pages/security/defender/detection-rule-templates'

const template = {
  GUID: '11111111-2222-3333-4444-555555555555',
  displayName: 'Mail forwarded outside',
  alertTitle: 'Mail forwarded',
  alertDescription: 'Mail was forwarded outside.',
  severity: 'high',
  frequency: 'PT3H',
  queryText:
    'EmailEvents | project Timestamp, ReportId, RecipientEmailAddress, SenderFromAddress',
  recommendedActions: 'Check it.',
  tactics: [
    {
      tactic: 'Collection',
      techniques: [{ technique: 'T1114', subTechniques: ['T1114.003'] }],
    },
    { tactic: 'Exfiltration', techniques: [] },
  ],
  entityMappings: {
    mailboxes: [{ primaryAddressColumn: 'RecipientEmailAddress' }],
    accounts: [{ upnColumn: 'SenderFromAddress' }],
  },
  customDetails: { Sender: 'SenderFromAddress' },
}

const openPage = (granted = ['Security.Defender.ReadWrite']) => {
  permissions.granted = granted
  renderWithProviders(<Page />)
  return userEvent.setup()
}

const openEdit = async (row = template) => {
  const user = openPage()
  const edit = tableProps.current.actions.find(
    (action) => action.label === 'Edit Template'
  )
  act(() => edit.customFunction(row))
  await screen.findByRole('heading', {
    name: 'Edit Custom Detection Template',
  })
  await waitFor(() => expect(field('Rule name')).toHaveValue(row.displayName))
  return user
}

const field = (name) => screen.getByRole('textbox', { name })
const save = (name) => screen.getByRole('button', { name })
const sent = () => api.post.mutate.mock.calls[0][0]

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Custom detection template conversions', () => {
  it('gives back the template it was given', () => {
    const { GUID, ...saved } = template
    expect(formToTemplate(templateToForm(template))).toEqual(saved)
    expect(GUID).toBeTruthy()
  })

  it.each(starters.rules.map((rule) => [rule.id, rule]))(
    'keeps the starting point %s as it is',
    (_, rule) => {
      expect(formToTemplate(templateToForm(rule.template))).toEqual(
        rule.template
      )
    }
  )

  it('groups sub-techniques under their technique, in any spelling', () => {
    const form = templateToForm(template)
    form.tactics = [
      {
        tactic: { value: 'Persistence' },
        techniques: 't1098, T1098.005 T1098.003; T1136',
      },
    ]
    expect(formToTemplate(form).tactics).toEqual([
      {
        tactic: 'Persistence',
        techniques: [
          {
            technique: 'T1098',
            subTechniques: ['T1098.005', 'T1098.003'],
          },
          { technique: 'T1136' },
        ],
      },
    ])
  })

  it('refuses text that is not a technique ID', () => {
    expect(validTechniques('T1098, T1098.005')).toBe(true)
    expect(validTechniques('')).toBe(true)
    expect(validTechniques('Account manipulation')).toContain('T1098')
  })

  it('leaves out entity identifiers and details left blank', () => {
    const form = templateToForm(template)
    form.entities = [
      {
        type: { value: 'accounts' },
        columns: { upnColumn: '  ', aadUserIdColumn: 'Id' },
      },
      { type: { value: 'hosts' }, columns: {} },
    ]
    form.customDetails = [{ name: 'Sender', column: '' }]
    const body = formToTemplate(form)
    expect(body.entityMappings).toEqual({
      accounts: [{ aadUserIdColumn: 'Id' }],
    })
    expect(body.customDetails).toBeUndefined()
  })
})

describe('Custom detection templates page', () => {
  it('fills the form from a starting point and saves it, saying where it comes from', async () => {
    const user = openPage()
    await user.click(screen.getByRole('button', { name: 'Add Template' }))
    expect(save('Save Template')).toBeDisabled()
    await user.click(screen.getByRole('combobox', { name: 'Start from' }))
    const [starter] = starters.rules
    await user.click(await screen.findByRole('option', { name: starter.label }))

    await waitFor(() =>
      expect(field('Rule name')).toHaveValue(starter.template.displayName)
    )
    expect(screen.getByText(starter.needs, { exact: false })).toBeVisible()
    expect(
      screen.getByRole('link', { name: starters.attribution })
    ).toHaveAttribute('href', starter.source)
    expect(screen.getByText('Licence notice')).toBeInTheDocument()

    await waitFor(() => expect(save('Save Template')).toBeEnabled())
    await user.click(save('Save Template'))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(sent().url).toBe('/api/AddDefenderDetectionRuleTemplate')
    expect(sent().data).toEqual({ GUID: undefined, ...starter.template })
  })

  it('edits a template and sends every field back', async () => {
    const user = await openEdit()
    await user.clear(field('Alert title'))
    await user.click(field('Alert title'))
    await user.paste('Changed title')
    await waitFor(() => expect(save('Update Template')).toBeEnabled())
    await user.click(save('Update Template'))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { GUID, ...saved } = template
    expect(sent().url).toBe('/api/EditDefenderDetectionRuleTemplate')
    expect(sent().data).toEqual({
      ...saved,
      GUID,
      alertTitle: 'Changed title',
    })
  })

  it('does not save a half-filled or repeated alert detail', async () => {
    const user = await openEdit()
    await user.click(screen.getByRole('button', { name: 'Add detail' }))
    await waitFor(() => expect(save('Update Template')).toBeDisabled())

    const names = screen.getAllByRole('textbox', { name: /Name on the alert/ })
    const columns = screen.getAllByRole('textbox', { name: /Query column/ })
    await user.type(names[1], 'Sender')
    await user.type(columns[1], 'SenderMailFromAddress')
    expect(await screen.findByText('Use each name once')).toBeInTheDocument()
    expect(save('Update Template')).toBeDisabled()

    await user.type(names[1], ' address')
    await waitFor(() => expect(save('Update Template')).toBeEnabled())
  })

  it('says the rule runs over the last 30 days and where alerts show', async () => {
    const user = openPage()
    await user.click(screen.getByRole('button', { name: 'Add Template' }))
    expect(screen.getByText(/runs at once over the last 30 days/)).toBeVisible()
    expect(screen.getByText(/at most 150 a run/)).toBeVisible()
    expect(screen.getByText(/Incidents and Alerts pages/)).toBeVisible()
  })

  it('says on delete that rules stay, and offers writes only to writers', () => {
    openPage()
    const remove = tableProps.current.actions.find(
      (action) => action.label === 'Delete Template'
    )
    expect(remove.confirmText).toContain(
      'Rules it already created stay in your tenants'
    )
    expect(remove.confirmText).toContain('Custom Detections page')
    expect(remove.data).toEqual({ ID: 'GUID' })
    expect(remove.condition(template)).toBe(true)
  })

  it('hides the writes from a read-only technician', () => {
    openPage(['Security.Defender.Read'])
    expect(
      screen.queryByRole('button', { name: 'Add Template' })
    ).not.toBeInTheDocument()
    for (const action of tableProps.current.actions) {
      expect(action.condition(template)).toBe(false)
    }
  })
})
