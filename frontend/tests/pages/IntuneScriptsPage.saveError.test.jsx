import React from 'react'
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import axios from 'axios'
import { renderWithProviders } from '../test-utils'

const row = { id: 'script-1', displayName: 'Map drives', scriptType: 'Windows' }

vi.mock('../../src/components/CippComponents/CippTablePage', () => ({
  CippTablePage: ({ actions }) => (
    <button onClick={() => actions.find((a) => a.label === 'Edit Script').customFunction(row)}>
      edit row
    </button>
  ),
}))
vi.mock('../../src/components/CippComponents/CippReportDBControls', () => ({
  useCippReportDB: () => ({ cacheColumns: [] }),
}))
vi.mock('../../src/components/CippComponents/CippIntuneDeploymentStatus.jsx', () => ({
  CippIntuneDeploymentStatus: () => null,
}))
vi.mock('../../src/components/CippComponents/CippCodeBlock', () => ({
  CippCodeBlock: ({ code, onChange }) => (
    <textarea aria-label="editor" value={code} onChange={(e) => onChange(e.target.value)} />
  ),
}))

import Page from '../../src/pages/endpoint/MEM/list-scripts/index.jsx'

const scriptBody = { ...row, scriptContent: Buffer.from('old line').toString('base64') }

const editAndSave = async () => {
  const user = userEvent.setup()
  renderWithProviders(<Page />)
  await user.click(screen.getByRole('button', { name: 'edit row' }))
  const editor = await screen.findByLabelText('editor')
  await user.clear(editor)
  await user.type(editor, 'new line')
  await user.click(screen.getByRole('button', { name: 'save' }))
  return user
}

describe('Intune scripts page, saving an edited script', () => {
  beforeEach(() => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => ({ ok: true, json: async () => scriptBody }))
    )
  })
  afterEach(() => {
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('keeps the editor open with the edits and shows the error when the save fails', async () => {
    const post = vi.spyOn(axios, 'post').mockRejectedValue({
      response: { status: 500, data: 'Failed to update script: not there' },
    })
    await editAndSave()

    expect(await screen.findByText(/Failed to update script: not there/)).toBeInTheDocument()
    expect(screen.getByLabelText('editor')).toHaveValue('new line')
    expect(post).toHaveBeenCalledTimes(1)
  })

  it('closes the editor after a save that worked', async () => {
    const post = vi.spyOn(axios, 'post').mockResolvedValue({ data: { Results: null } })
    await editAndSave()

    await waitFor(() => expect(screen.queryByLabelText('editor')).not.toBeInTheDocument())
    const sent = JSON.parse(post.mock.calls[0][1].IntuneScript)
    expect(Buffer.from(sent.scriptContent, 'base64').toString()).toBe('new line')
  })
})
