import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { act, render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'

const captured = vi.hoisted(() => ({ fields: {}, mutate: null }))
vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  default: (props) => {
    captured.fields[props.name] = props
    return null
  },
}))
vi.mock(
  '../../../src/components/CippComponents/CippFormTenantSelector',
  () => ({
    CippFormTenantSelector: () => null,
  })
)
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ children, footer }) => (
    <div>
      {children}
      {footer}
    </div>
  ),
}))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../../src/api/ApiCall', () => ({
  ApiPostCall: () => ({
    mutate: captured.mutate,
    isPending: false,
    isSuccess: false,
  }),
  ApiGetCall: () => ({ data: [], isSuccess: true }),
}))
vi.mock('../../../src/hooks/use-settings', () => ({
  useSettings: () => ({ currentTenant: 'contoso.com' }),
}))

import { CippAddConnectorDrawer } from '../../../src/components/CippComponents/CippAddConnectorDrawer'
import { CippDeployContactTemplateDrawer } from '../../../src/components/CippComponents/CippDeployContactTemplateDrawer'
import { CippDeployGroupTemplateDrawer } from '../../../src/components/CippComponents/CippDeployGroupTemplateDrawer'

beforeEach(() => {
  captured.fields = {}
  captured.mutate = vi.fn()
})

describe('Deploy Contact Template drawer', () => {
  it('does not share its template cache with the connector drawer', () => {
    render(<CippAddConnectorDrawer />)
    const connectorKey = captured.fields.TemplateList.api.queryKey
    render(<CippDeployContactTemplateDrawer />)

    expect(captured.fields.TemplateList.api.url).toBe(
      '/api/ListContactTemplates'
    )
    expect(captured.fields.TemplateList.api.queryKey).not.toBe(connectorKey)
  })

  it('reads the list that adding, editing or deleting a template reloads', () => {
    render(<CippDeployContactTemplateDrawer />)

    // Without excludeTenantFilter the picker adds the tenant to its key, and the reload misses it
    expect(captured.fields.TemplateList.api).toMatchObject({
      queryKey: 'Contact Templates',
      excludeTenantFilter: true,
    })
  })
})

describe('Deploy Group Template drawer', () => {
  it('offers Microsoft 365 Group, so such a template shows its type', () => {
    render(<CippDeployGroupTemplateDrawer />)

    expect(captured.fields.groupType.options).toContainEqual({
      label: 'Microsoft 365 Group',
      value: 'm365',
    })
  })

  it('sends the subscribe members setting and owners of the chosen template', async () => {
    render(<CippDeployGroupTemplateDrawer />)
    const { api, formControl } = captured.fields.TemplateList
    const template = {
      GUID: 'template-1',
      groupType: 'm365',
      displayName: 'Sales',
      username: 'sales',
      subscribeMembers: true,
      owners: [{ label: 'a@contoso.com', value: 'a@contoso.com' }],
    }
    // The picker hands over only the properties named in addedField
    const addedFields = Object.fromEntries(
      Object.entries(api.addedField).map(([key, source]) => [
        key,
        template[source],
      ])
    )
    act(() =>
      formControl.setValue('TemplateList', { value: 'template-1', addedFields })
    )
    await waitFor(() =>
      expect(formControl.getValues('displayName')).toBe('Sales')
    )
    await userEvent.click(
      screen.getByRole('button', { name: 'Deploy Template' })
    )

    expect(captured.mutate).toHaveBeenCalledTimes(1)
    expect(captured.mutate.mock.calls[0][0].data).toMatchObject({
      groupType: 'm365',
      subscribeMembers: true,
      owners: template.owners,
    })

    // Exchange makes these groups and refuses an app as owner
    act(() => formControl.setValue('groupType', 'distribution'))
    await waitFor(() => expect(formControl.getValues('owners')).toBeNull())
  })
})
