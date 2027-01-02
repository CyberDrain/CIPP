import React from 'react'
import { it, expect, vi } from 'vitest'
import { render, screen, fireEvent } from '@testing-library/react'
import { Controller } from 'react-hook-form'
import router from '../mocks/next-router'

vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
import { api, getResult } from '../mocks/api-call'

vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({ CippUserSwitcher: () => null }))
vi.mock('../../src/components/CippFormPages/CippFormPage', () => ({
  default: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippFormPages/CippAddEditUser', () => ({
  default: ({ formControl }) =>
    ['jobTitle', 'customData.extension_badge'].map((name) => (
      <Controller
        key={name}
        name={name}
        control={formControl.control}
        render={({ field }) => <input aria-label={name} {...field} value={field.value ?? ''} />}
      />
    )),
}))

import Page from '../../src/pages/identity/administration/users/user/edit.jsx'

const userRead = (id, jobTitle) => getResult({ isFetchedAfterMount: true, data: [{ id, jobTitle, assignedLicenses: [] }] })
const loading = getResult({ isSuccess: false, isFetching: true })
const users = { a: userRead('a', 'Job A'), b: loading }
api.get = (opts) => users[new URLSearchParams(opts?.url?.split('?')[1]).get('UserId')] ?? getResult()

it('keeps entered custom data when the same user is read again, but not when another user is opened', () => {
  router.query = { userId: 'a' }
  const { rerender } = render(<Page />)
  fireEvent.change(screen.getByLabelText('customData.extension_badge'), { target: { value: 'badge of A' } })

  users.a = userRead('a', 'Job A2')
  rerender(<Page />)
  expect(screen.getByLabelText('jobTitle')).toHaveValue('Job A2')
  expect(screen.getByLabelText('customData.extension_badge')).toHaveValue('badge of A')

  router.query = { userId: 'b' }
  rerender(<Page />)
  users.b = userRead('b', 'Job B')
  rerender(<Page />)
  expect(screen.getByLabelText('jobTitle')).toHaveValue('Job B')
  expect(screen.getByLabelText('customData.extension_badge')).toHaveValue('')
})
