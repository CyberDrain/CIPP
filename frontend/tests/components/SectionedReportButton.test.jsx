import React from 'react'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult } from '../mocks/api-call'
import {
  SharingReportButton,
  SHARING_REPORT_SECTIONS,
} from '../../src/components/CippPdf/SharingReportButton'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)

let fetchMock

beforeEach(() => {
  api.get = () => getResult({ data: { reportDefaults: {} } })
  fetchMock = vi.fn(() =>
    Promise.resolve({
      ok: true,
      blob: () =>
        Promise.resolve(new Blob(['%PDF-'], { type: 'application/pdf' })),
    })
  )
  vi.stubGlobal('fetch', fetchMock)
  URL.createObjectURL = vi.fn(() => 'blob:report')
  URL.revokeObjectURL = vi.fn()
})

afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('SectionedReportButton', () => {
  it('sends every section on, then re-renders without a section switched off', async () => {
    renderWithProviders(
      <SharingReportButton
        sharingData={{ summary: {} }}
        tenantName="Contoso"
      />,
      { settings: settingsWith({ currentTenant: 'contoso.onmicrosoft.com' }) }
    )
    await userEvent.click(
      screen.getByRole('button', { name: /export report/i })
    )
    await waitFor(() => expect(fetchMock).toHaveBeenCalled())
    const first = JSON.parse(fetchMock.mock.calls.at(-1)[1].body)
    expect(Object.keys(first.sections)).toEqual(
      SHARING_REPORT_SECTIONS.map((section) => section.key)
    )
    expect(Object.values(first.sections).every(Boolean)).toBe(true)

    // jsdom ignores media queries, so the desktop-only panel counts as hidden here
    fireEvent.click(screen.getByLabelText('External recipients'))
    await waitFor(() =>
      expect(
        JSON.parse(fetchMock.mock.calls.at(-1)[1].body).sections.recipients
      ).toBe(false)
    )
  })

  it('stays disabled until there is data to report', () => {
    renderWithProviders(
      <SharingReportButton sharingData={null} tenantName="Contoso" />,
      { settings: settingsWith({ currentTenant: 'contoso.onmicrosoft.com' }) }
    )
    expect(
      screen.getByRole('button', { name: /export report/i })
    ).toBeDisabled()
  })
})
