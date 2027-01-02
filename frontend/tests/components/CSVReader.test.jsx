import { waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import CSVReader from '../../src/components/CSVReader'

// A comma too many in the header line gives a column without a name, which the preview table
// cannot build a column for.
it('leaves out columns without a header and keeps the named ones', async () => {
  const onDrop = vi.fn()
  const { container } = renderWithProviders(
    <CSVReader
      config={{ header: true, skipEmptyLines: true }}
      onDrop={onDrop}
    />
  )

  await userEvent.upload(
    container.querySelector('input[type="file"]'),
    new File(
      ['displayName,,mail\nAnna,note,anna@example.com\n'],
      'guests.csv',
      {
        type: 'text/csv',
      }
    )
  )

  await waitFor(() => expect(onDrop).toHaveBeenCalled())
  expect(onDrop).toHaveBeenCalledWith([
    { displayName: 'Anna', mail: 'anna@example.com' },
  ])
})
