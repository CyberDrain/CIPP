import React from 'react'
import { http, HttpResponse } from 'msw'
import { within, expect, userEvent, waitFor } from 'storybook/test'
import Drawer from '../../../src/components/CippComponents/CippTenantAllowBlockListDeployDrawer'
import { templates } from './CippTenantAllowBlockListDeployDrawer.fixtures'

export default {
  title: 'Components/CippTenantAllowBlockListDeployDrawer',
  component: Drawer,
  parameters: {
    msw: {
      handlers: [
        http.get('/api/ListTenantAllowBlockListTemplates', () =>
          HttpResponse.json(templates)
        ),
        http.get('/api/ListTenants', () =>
          HttpResponse.json([
            { displayName: 'Test tenant', defaultDomainName: 'testdomain.com' },
          ])
        ),
        http.post('/api/AddTenantAllowBlockList', () =>
          HttpResponse.json({ Results: 'Simulated deployment' })
        ),
      ],
    },
  },
}

export const OverlappingTemplates = {
  play: async ({ canvasElement }) => {
    const page = within(canvasElement.ownerDocument.body)
    await userEvent.click(page.getByRole('button', { name: 'Deploy Template' }))
    const picker = await page.findByRole('combobox', {
      name: /Select Templates/,
    })
    await waitFor(() =>
      expect(
        page.getByRole('button', { name: 'Refresh templates' })
      ).toBeEnabled()
    )
    for (const row of templates) {
      if (picker.getAttribute('aria-expanded') !== 'true') {
        await userEvent.click(picker)
        if (picker.getAttribute('aria-expanded') !== 'true') {
          await userEvent.keyboard('{ArrowDown}')
        }
      }
      await userEvent.click(
        await page.findByRole('option', { name: new RegExp(row.templateName) })
      )
    }
    if (picker.getAttribute('aria-expanded') === 'true') {
      await userEvent.keyboard('{Escape}')
    }
    await expect(page.getAllByText('Allow / Block conflict')).toHaveLength(3)
    const toggle = page.getByRole('button', { name: 'By template' })
    const left = toggle.getBoundingClientRect().left
    await userEvent.click(toggle)
    await userEvent.click(page.getByRole('button', { name: 'Expand all' }))
    await waitFor(() =>
      expect(
        page
          .getByRole('button', { name: 'Combined list' })
          .getBoundingClientRect().left
      ).toBeCloseTo(left, 0)
    )
    await userEvent.click(page.getByRole('button', { name: 'Collapse all' }))
    await userEvent.click(page.getByRole('button', { name: 'Combined list' }))
    await expect(page.getByText(/5 templates.*12 unique entries/)).toBeVisible()
  },
}
