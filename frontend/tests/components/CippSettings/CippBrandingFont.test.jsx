import React from 'react'
import { screen, waitFor, fireEvent } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, getResult, postResult } from '../../mocks/api-call'
import CippBrandingSettings from '../../../src/components/CippSettings/CippBrandingSettings'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/components/CippPdf/CippBrandingReportPreview', () => ({
  default: () => <div data-testid="report-preview" />,
}))
vi.mock(
  '../../../src/components/CippSettings/CippBrandingCoverPreview',
  async (importOriginal) => ({
    ...(await importOriginal()),
    default: () => <div data-testid="cover-preview" />,
  })
)

const branding = {
  colour: '#F77F00',
  fonts: [
    { id: 'font-1', name: 'Poppins Regular' },
    { id: 'font-2', name: 'Poppins Bold' },
  ],
  fontImageId: 'font-1',
  fontBoldImageId: null,
}
const brandingResult = getResult({ data: branding, dataUpdatedAt: 1 })
const presetsResult = getResult({ data: [] })

let mutate
let mutateAsync

beforeEach(() => {
  api.get = (opts) =>
    opts.url === '/api/ListBrandingSettings' ? brandingResult : presetsResult
  mutate = vi.fn()
  mutateAsync = vi.fn(() => Promise.resolve({ data: { Results: 'ok' } }))
  api.post = postResult({ mutate, mutateAsync })
  vi.spyOn(window, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  vi.restoreAllMocks()
})

const lastPost = (action) =>
  [...mutate.mock.calls, ...mutateAsync.mock.calls]
    .map(([request]) => request.data)
    .filter((data) => data.Action === action)
    .at(-1)

const uploadFont = (file) =>
  fireEvent.change(document.getElementById('font-upload'), {
    target: { files: [file] },
  })

describe('CippBrandingSettings report font', () => {
  it('lists the uploaded fonts and shows the selected text font', () => {
    renderWithProviders(<CippBrandingSettings />)

    expect(screen.getByText('Report Font')).toBeInTheDocument()
    expect(screen.getByRole('combobox', { name: 'Text font' })).toHaveValue(
      'Poppins Regular'
    )
    expect(
      screen.getByRole('combobox', { name: 'Bold text font' })
    ).toHaveValue('Bold version of the text font')
    expect(screen.getByText('Poppins Bold')).toBeInTheDocument()
  })

  it('saves the selected font ids with the branding', async () => {
    renderWithProviders(<CippBrandingSettings />)

    await userEvent.click(
      screen.getByRole('button', { name: /save branding/i })
    )

    expect(lastPost('Set')).toMatchObject({
      fontImageId: 'font-1',
      fontBoldImageId: '',
    })
  })

  it('puts an uploaded bold face in the bold slot', async () => {
    mutateAsync.mockResolvedValueOnce({
      data: {
        Results: {
          id: 'font-3',
          name: 'Lato Bold',
          weight: 700,
          italic: false,
        },
      },
    })
    renderWithProviders(<CippBrandingSettings />)

    uploadFont(new File(['font bytes'], 'Lato-Bold.ttf', { type: 'font/ttf' }))

    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: 'Bold text font' })
      ).toHaveValue('Lato Bold')
    )
    expect(lastPost('UploadFont').data).toMatch(/^data:/)
    await userEvent.click(
      screen.getByRole('button', { name: /save branding/i })
    )
    expect(lastPost('Set')).toMatchObject({
      fontImageId: 'font-1',
      fontBoldImageId: 'font-3',
    })
  })

  it('refuses a file that is not a TrueType font without uploading it', () => {
    renderWithProviders(<CippBrandingSettings />)

    uploadFont(new File(['<svg/>'], 'logo.svg', { type: 'image/svg+xml' }))

    expect(window.alert).toHaveBeenCalledWith(
      'Upload a TrueType font file (.ttf).'
    )
    expect(lastPost('UploadFont')).toBeUndefined()
  })

  it('goes back to Helvetica when the selected font is deleted', async () => {
    renderWithProviders(<CippBrandingSettings />)

    const chip = screen
      .getByText('Poppins Regular', { selector: '.MuiChip-label' })
      .closest('.MuiChip-root')
    await userEvent.click(chip.querySelector('.MuiChip-deleteIcon'))

    await waitFor(() =>
      expect(lastPost('DeleteImage')).toEqual({
        Action: 'DeleteImage',
        kind: 'font',
        id: 'font-1',
      })
    )
    await waitFor(() =>
      expect(screen.getByRole('combobox', { name: 'Text font' })).toHaveValue(
        'Helvetica (default)'
      )
    )
  })
})
