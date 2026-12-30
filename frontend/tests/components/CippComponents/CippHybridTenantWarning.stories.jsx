import React from 'react'
import { http, HttpResponse } from 'msw'
import { Box } from '@mui/material'
import { within, expect } from 'storybook/test'
import { CippHybridTenantWarning } from '../../../src/components/CippComponents/CippHybridTenantWarning'

export default {
  title: 'Components/CippComponents/CippHybridTenantWarning',
  component: CippHybridTenantWarning,
  tags: ['autodocs'],
}

export const HybridTenantAlert = {
  parameters: {
    msw: {
      handlers: [
        http.get('/api/ListGraphRequest', () =>
          HttpResponse.json({
            Results: [
              {
                onPremisesSyncEnabled: true,
                onPremisesLastSyncDateTime: new Date(
                  Date.now() - 20 * 60000
                ).toISOString(),
              },
            ],
          })
        ),
      ],
    },
  },
  render: () => (
    <Box sx={{ width: '100%', maxWidth: 640 }}>
      <CippHybridTenantWarning tenantFilter="contoso.com" />
    </Box>
  ),
  play: async ({ canvasElement, step }) => {
    const canvas = within(canvasElement)

    await step(
      'renders the full-width warning alert with last sync time',
      async () => {
        const alert = await canvas.findByRole('alert')
        expect(alert).toHaveTextContent(/Directory synchronisation/i)
        expect(alert).toHaveTextContent(/Last sync:/i)
        const alertRect = alert.getBoundingClientRect()
        const containerRect =
          canvasElement.firstElementChild.getBoundingClientRect()
        expect(alertRect.width).toBeGreaterThan(200)
        expect(alertRect.right).toBeLessThanOrEqual(containerRect.right + 1)
      }
    )
  },
}
