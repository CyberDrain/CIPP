import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { useForm } from 'react-hook-form'
import { LocalizationProvider } from '@mui/x-date-pickers/LocalizationProvider'
import { AdapterDateFns } from '@mui/x-date-pickers/AdapterDateFns'
import { renderWithProviders } from '../../test-utils'
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('next/router', () => ({ useRouter: () => ({ query: {} }) }))
vi.mock(
  '../../../src/components/CippComponents/CippFormTenantSelector',
  () => ({ CippFormTenantSelector: () => null })
)
vi.mock('../../../src/hooks/use-push-subscription', () => ({
  pushEnrolmentHint: () => '',
  usePushDevices: () => ({ devices: [] }),
}))

import CippSchedulerForm from '../../../src/components/CippFormPages/CippSchedulerForm'

const COMMAND = {
  Function: 'Set-CIPPMailboxPermission',
  Parameters: [
    { Name: 'UserId', Type: 'System.String', Required: true },
    { Name: 'AutoMap', Type: 'System.Boolean' },
    {
      Name: 'AsCmdletObject',
      Type: 'System.Management.Automation.SwitchParameter',
    },
  ],
}

const TASK = {
  RowKey: 'task-1',
  Name: 'Mailbox task',
  Tenant: { label: 'contoso.com', value: 'contoso.com', type: 'Tenant' },
  Command: COMMAND.Function,
  ScheduledTime: '2030-01-01T10:00:00Z',
  Recurrence: '0',
  Parameters: { UserId: 'shared@contoso.com', autoMap: false },
}

const Form = ({ values, taskId }) => {
  const formControl = useForm({
    mode: 'onBlur',
    defaultValues: {
      tenantFilter: { label: 'contoso.com', value: 'contoso.com' },
      taskType: { value: 'scheduled', label: 'Scheduled Task' },
      ...values,
    },
  })
  return (
    <LocalizationProvider dateAdapter={AdapterDateFns}>
      <CippSchedulerForm formControl={formControl} taskId={taskId} fullWidth />
    </LocalizationProvider>
  )
}

const newTask = (parameters) => ({
  Name: 'Mailbox task',
  ScheduledTime: 1893492000,
  Recurrence: { value: '0', label: 'Once' },
  command: {
    label: COMMAND.Function,
    value: COMMAND.Function,
    addedFields: COMMAND,
  },
  parameters,
})

describe('CippSchedulerForm submit', () => {
  let post

  beforeEach(() => {
    post = postResult()
    api.post = () => post
    const data = {
      '/api/ListFunctionParameters?Module=CIPPCore': [COMMAND],
      '/api/ListScheduledItems': [TASK],
      '/api/ListTenants?AllTenantSelector=true': [
        { defaultDomainName: 'contoso.com', displayName: 'contoso.com' },
      ],
    }
    const results = Object.fromEntries(
      Object.entries(data).map(([url, rows]) => [
        url,
        getResult({ data: rows }),
      ])
    )
    const empty = getResult()
    api.get = ({ url }) => results[url] ?? empty
  })

  const submitted = async () => {
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    return post.mutate.mock.calls[0][0].data.parameters
  }

  it('does not save a task while a required parameter is empty', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Form values={newTask({})} />)
    await user.click(screen.getByRole('button', { name: 'Add Schedule' }))

    expect(
      await screen.findByText('This field is required')
    ).toBeInTheDocument()
    expect(screen.getByText(/The task is not saved/)).toBeInTheDocument()
    expect(post.mutate).not.toHaveBeenCalled()
  })

  it('leaves out switches a new task does not set, so the command keeps its default', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <Form values={newTask({ UserId: 'shared@contoso.com' })} />
    )
    await user.click(screen.getByRole('button', { name: 'Add Schedule' }))

    expect(await submitted()).toEqual({ UserId: 'shared@contoso.com' })

    // an error after the save does not claim the task was not saved
    await user.clear(screen.getByRole('textbox', { name: /UserId/ }))
    await user.tab()
    expect(
      await screen.findByText('This field is required')
    ).toBeInTheDocument()
    expect(screen.queryByText(/The task is not saved/)).not.toBeInTheDocument()
  })

  it('sends a required switch that is left off, as the command has no default for it', async () => {
    const user = userEvent.setup()
    const command = {
      Function: 'Set-CIPPAlwaysShowFrom',
      Parameters: [
        { Name: 'AlwaysShowFrom', Type: 'System.Boolean', Required: true },
        {
          Name: 'RunOnAllUsersInTenant',
          Type: 'System.Management.Automation.SwitchParameter',
        },
      ],
    }
    renderWithProviders(
      <Form
        values={{
          ...newTask({}),
          command: {
            label: command.Function,
            value: command.Function,
            addedFields: command,
          },
        }}
      />
    )
    expect(
      screen.getByRole('switch', { name: 'AlwaysShowFrom *' })
    ).not.toBeChecked()
    await user.click(screen.getByRole('button', { name: 'Add Schedule' }))

    expect(await submitted()).toEqual({ AlwaysShowFrom: false })
  })

  it('leaves the same switches out of the advanced parameters JSON', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <Form values={newTask({ UserId: 'shared@contoso.com' })} />
    )
    await user.click(
      screen.getByRole('switch', { name: 'Use advanced parameters' })
    )
    await user.click(screen.getByRole('button', { name: 'Add Schedule' }))

    expect(await submitted()).toEqual({ UserId: 'shared@contoso.com' })
  })

  it('sends a false typed in the advanced parameters JSON', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <Form
        values={{
          ...newTask({}),
          advancedParameters: true,
          RawJsonParameters: '{"AutoMap":false}',
        }}
      />
    )
    await user.click(screen.getByRole('button', { name: 'Add Schedule' }))

    expect(await submitted()).toEqual({ AutoMap: false })
  })

  it('keeps a stored false when the task is edited', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Form taskId="task-1" />)
    await user.click(
      await screen.findByRole('button', { name: 'Edit Schedule' })
    )

    expect(await submitted()).toEqual({
      UserId: 'shared@contoso.com',
      AutoMap: false,
    })
  })

  const storedTask = (stored) => {
    const get = api.get
    const task = getResult({ data: [{ ...TASK, ...stored }] })
    api.get = (args) =>
      args.url === '/api/ListScheduledItems' ? task : get(args)
  }

  it('keeps the recurrence of an edited task and clears it when the task type is switched', async () => {
    const user = userEvent.setup()
    storedTask({ Recurrence: '7d' })
    renderWithProviders(<Form taskId="task-1" />)
    const recurrence = () =>
      screen.getByRole('combobox', { name: 'Recurrence' })
    await waitFor(() => expect(recurrence()).toHaveValue('Every 7 days'))
    await user.click(screen.getByRole('button', { name: 'Edit Schedule' }))
    await submitted()
    expect(post.mutate.mock.calls[0][0].data.Recurrence.value).toBe('7d')

    await user.click(screen.getByRole('button', { name: 'Triggered Task' }))
    await user.click(screen.getByRole('button', { name: 'Scheduled Task' }))
    expect(recurrence()).toHaveValue('')
  })

  it('keeps the check frequency of an edited triggered task', async () => {
    storedTask({
      Recurrence: '4h',
      Trigger: { Type: { value: 'DeltaQuery', label: 'Delta Query' } },
    })
    renderWithProviders(<Form taskId="task-1" />)
    await waitFor(() =>
      expect(
        screen.getByRole('combobox', { name: /Check Frequency/ })
      ).toHaveValue('Every 4 hours')
    )
  })

  it('keeps the check frequency and resource filter of a triggered task CIPP created itself', async () => {
    const user = userEvent.setup()
    storedTask({
      Recurrence: '15m',
      Trigger: {
        Type: 'DeltaQuery',
        DeltaResource: 'users',
        ResourceFilter: ['user-1'],
        EventType: 'deleted',
        ExecutionMode: 'once',
      },
    })
    renderWithProviders(<Form taskId="task-1" />)
    await screen.findByRole('combobox', { name: /Check Frequency/ })
    await user.click(screen.getByRole('button', { name: 'Edit Schedule' }))
    await submitted()
    const { Recurrence, Trigger } = post.mutate.mock.calls[0][0].data
    expect(Recurrence.value).toBe('15m')
    expect(Trigger.ResourceFilter).toEqual(['user-1'])
  })

  it('carries unsaved changes into the advanced parameters JSON when a task is edited', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Form taskId="task-1" />)
    const userId = await screen.findByRole('textbox', { name: /UserId/ })
    await user.clear(userId)
    await user.type(userId, 'other@contoso.com')
    await user.click(
      screen.getByRole('switch', { name: 'Use advanced parameters' })
    )
    await user.click(screen.getByRole('button', { name: 'Edit Schedule' }))

    expect(await submitted()).toEqual({
      UserId: 'other@contoso.com',
      AutoMap: false,
    })
  })
})
