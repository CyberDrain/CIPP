import React, { useEffect } from 'react'
import { describe, it, expect, vi } from 'vitest'
import { act, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import { api, getResult } from '../../mocks/api-call'
import { CippWizardOnboardingReentitle } from '../../../src/components/CippWizard/CippWizardOnboardingReentitle'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)

// Only the form values matter here, so the fields themselves are left out.
vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  __esModule: true,
  default: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippFormUserSelector', () => ({
  CippFormUserSelector: () => null,
}))
vi.mock('../../../src/components/CippWizard/CippWizardStepButtons', () => ({
  CippWizardStepButtons: () => null,
}))
vi.mock('../../../src/components/CippWizard/CippWizardOnboardingSetup', () => ({
  SETUP_FIELD: 'HIDDEN_setup',
  CippWizardOnboardingSetup: () => null,
}))

const scan = getResult({ data: { Results: { Findings: [], Snapshot: null } } })
const empty = getResult({ data: [] })

let wizardForm = null
function Harness() {
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: {
      tenantFilter: { label: 'testdomain.com', value: 'testdomain.com' },
      user: { label: 'Maria', value: 'user-1' },
    },
  })
  useEffect(() => {
    wizardForm = formControl
  }, [formControl])
  return (
    <CippWizardOnboardingReentitle
      formControl={formControl}
      currentStep={3}
      onPreviousStep={() => {}}
      onNextStep={() => {}}
    />
  )
}

describe('CippWizardOnboardingReentitle', () => {
  it('fills shared mailbox, shared calendar and SharePoint site access from the chosen user template', async () => {
    api.get = (opts) =>
      opts.url === '/api/ListUserOnboardingScan' ? scan : empty
    renderWithProviders(<Harness />)
    await waitFor(() =>
      expect(wizardForm.getValues('HIDDEN_reentitle.mode')).toBe('template')
    )

    const site = {
      label: 'Sales (https://contoso.sharepoint.com/sites/Sales)',
      value: 'https://contoso.sharepoint.com/sites/Sales',
      addedFields: {
        rootWebTemplate: 'Group',
        ownerPrincipalName: 'sales@contoso.com',
      },
    }
    act(() => {
      wizardForm.setValue('HIDDEN_reentitle.userTemplate', {
        label: 'Sales staff',
        value: 'template-1',
        addedFields: {
          sharedMailboxes: [
            { label: 'Info (info@contoso.com)', value: 'info@contoso.com' },
          ],
          sharedMailboxPermission: [{ label: 'Send As', value: 'SendAs' }],
          sharedCalendars: 'rota@contoso.com',
          sharedCalendarPermission: 'Reviewer',
          sharePointSites: [site],
          sharePointSiteRole: 'Owners',
        },
      })
    })

    await waitFor(() =>
      expect(wizardForm.getValues('Fixes')).toEqual([
        {
          Key: 'GrantSharedMailboxAccess',
          Params: {
            Items: [
              {
                Mailbox: 'info@contoso.com',
                AccessRights: ['SendAs'],
                AutoMap: true,
              },
            ],
          },
        },
        {
          Key: 'GrantSharedCalendarAccess',
          Params: {
            Items: [{ Mailbox: 'rota@contoso.com', Permissions: 'Reviewer' }],
          },
        },
        {
          Key: 'AddSharePointSites',
          Params: {
            Items: [
              {
                URL: 'https://contoso.sharepoint.com/sites/Sales',
                Role: 'Owners',
                SharePointType: 'Group',
                GroupId: 'sales@contoso.com',
              },
            ],
          },
        },
      ])
    )
    expect(
      wizardForm.getValues('HIDDEN_reentitle.sharedCalendarPermission')
    ).toEqual({
      label: 'Reviewer',
      value: 'Reviewer',
    })
  })
})
