import { createEvent, fireEvent, screen } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { vi } from 'vitest'
import { renderWithProviders } from '../../test-utils'
import CippFormComponent from '../../../src/components/CippComponents/CippFormComponent'

// The file branch passed onChange to the native input as well, so a handler ran twice for one
// selection: first with the change event, then with the file.
const Harness = ({ onChange, ...props }) => {
  const formControl = useForm()
  return (
    <CippFormComponent
      type="file"
      name="upload"
      label="Upload"
      formControl={formControl}
      onChange={onChange}
      {...props}
    />
  )
}

describe('CippFormComponent — file', () => {
  it('calls onChange once, with the selected file', () => {
    const onChange = vi.fn()
    const { container } = renderWithProviders(<Harness onChange={onChange} />)
    const file = new File(['x'], 'setup.msi')

    fireEvent.change(container.querySelector('#file-input-upload'), {
      target: { files: [file] },
    })

    expect(onChange).toHaveBeenCalledTimes(1)
    expect(onChange).toHaveBeenCalledWith(file)
  })

  describe('drag and drop', () => {
    // jsdom only takes a real FileList for input.files and has no DataTransfer to build one
    const drop = (props, file) => {
      const onChange = vi.fn()
      const { container } = renderWithProviders(<Harness onChange={onChange} {...props} />)
      Object.defineProperty(container.querySelector('#file-input-upload'), 'files', {
        writable: true,
        value: [],
      })
      const box = screen.getByText('Click to upload file or drag and drop')
      const event = createEvent.drop(box, { dataTransfer: { files: [file] } })
      fireEvent(box, event)
      return { onChange, event }
    }

    it('takes a dropped file like a picked one and keeps the browser from opening it', () => {
      const file = new File(['x'], 'Report.XML')
      const { onChange, event } = drop({ accept: '.zip,.xml' }, file)

      expect(event.defaultPrevented).toBe(true)
      expect(onChange).toHaveBeenCalledTimes(1)
      expect(onChange).toHaveBeenCalledWith(file)
      expect(screen.getByText('Report.XML')).toBeInTheDocument()
    })

    it('cancels dragover, without which the browser never fires drop on the box', () => {
      renderWithProviders(<Harness />)
      const box = screen.getByText('Click to upload file or drag and drop')
      const event = createEvent.dragOver(box)
      fireEvent(box, event)
      expect(event.defaultPrevented).toBe(true)
    })

    it('matches accepted MIME types', () => {
      const file = new File(['x'], 'icon', { type: 'image/jpeg' })
      expect(drop({ accept: 'image/png,image/jpeg' }, file).onChange).toHaveBeenCalledWith(file)
    })

    it.each([
      ['a type the field does not accept', { accept: '.xml' }],
      ['a file while the field is disabled', { disabled: true }],
    ])('ignores %s without opening it', (_, props) => {
      const { onChange, event } = drop(props, new File(['x'], 'notes.txt', { type: 'text/plain' }))

      expect(event.defaultPrevented).toBe(true)
      expect(onChange).not.toHaveBeenCalled()
    })
  })
})
