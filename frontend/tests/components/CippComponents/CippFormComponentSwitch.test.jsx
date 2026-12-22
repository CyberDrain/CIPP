import { useEffect } from 'react'
import { fireEvent, screen } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { vi } from 'vitest'
import { renderWithProviders } from '../../test-utils'
import CippFormComponent from '../../../src/components/CippComponents/CippFormComponent'

// The switch passed inputRef, which MUI 9's Switch no longer accepts: it reached the DOM (React warned about an unknown
// prop) and react-hook-form lost the input's ref. The ref now goes through slotProps.input.
const Harness = ({ onReady, slotProps }) => {
  const formControl = useForm({ defaultValues: { enabled: false } })
  useEffect(() => {
    onReady?.(formControl)
  }, [formControl, onReady])
  return (
    <CippFormComponent
      type="switch"
      name="enabled"
      label="Enabled"
      formControl={formControl}
      slotProps={slotProps}
    />
  )
}

describe('CippFormComponent — switch', () => {
  it('renders without unknown DOM props and toggles the form value', () => {
    const errors = vi.spyOn(console, 'error').mockImplementation(() => {})
    let form
    renderWithProviders(<Harness onReady={(f) => (form = f)} />)
    fireEvent.click(screen.getByRole('switch', { name: 'Enabled' }))
    expect(form.getValues('enabled')).toBe(true)
    expect(errors.mock.calls.flat().join(' ')).not.toMatch(
      /inputRef|does not recognize/
    )
    errors.mockRestore()
  })

  it('hands react-hook-form the input ref, and keeps the caller slotProps', () => {
    let form
    renderWithProviders(
      <Harness
        onReady={(f) => (form = f)}
        slotProps={{ input: { 'aria-describedby': 'hint' } }}
      />
    )
    // react-hook-form only builds this focus handle when the field's ref callback receives an element.
    expect(typeof form.control._fields.enabled._f.ref.focus).toBe('function')
    expect(screen.getByRole('switch', { name: 'Enabled' })).toHaveAttribute(
      'aria-describedby',
      'hint'
    )
  })
})
